import Foundation

public struct ShelfItem: Codable, Sendable, Equatable, Identifiable {
    public var id: URL { url }
    public var url: URL
    public var name: String { url.lastPathComponent }
    private var bookmark: Data?
    private struct FileIdentity: Codable, Sendable, Equatable {
        let number: UInt64
        let volume: String

        init?(_ url: URL) {
            // Номер файла уникален только в пределах тома. stat следует по ссылке.
            var info = stat()
            guard stat(url.path, &info) == 0 else { return nil }
            number = info.st_ino
            let fresh = URL(fileURLWithPath: url.path, isDirectory: url.hasDirectoryPath)
            volume = (try? fresh.resourceValues(forKeys: [.volumeUUIDStringKey]))?.volumeUUIDString ?? "dev:\(info.st_dev)"
        }
    }
    private var identity: FileIdentity?
    private var pinned: Bool?
    public fileprivate(set) var stackID: UUID?
    private var directory: Bool?
    public var isDirectory: Bool { directory ?? url.hasDirectoryPath }
    public var isImage: Bool { !isDirectory && ShelfFileKind(name: name) == .image }
    private var screenshot: Bool?
    // Отсутствует у прежних записей и после ручного изменения состава.
    fileprivate var capturedAt: Date?
    fileprivate var added: Date?
    public var addedAt: Date { added ?? .distantPast }
    public var isPinned: Bool { pinned == true }
    public var isScreenshot: Bool { screenshot ?? ShelfFileState.isScreenshot(url) }
    public mutating func setPinned(_ value: Bool) { pinned = value ? true : nil }

    public init(url: URL) {
        self.init(url: url, screenshot: ShelfFileState.isScreenshot(url))
    }

    fileprivate init(url: URL, screenshot: Bool) {
        self.url = url
        identity = FileIdentity(url)
        directory = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory
        added = Date()
        self.screenshot = screenshot
        if screenshot && isImage {
            capturedAt = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
        }
        bookmark = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// При повторном использовании пути macOS может вернуть новый файл со stale=true.
    /// Не обновляем закладку, пока не проверена идентичность исходного файла.
    public func verifiedURL() -> URL? {
        if let identity, FileIdentity(url) == identity { return url }
        guard let bookmark else { return nil }
        var stale = false
        guard let resolved = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale),
              resolved.isFileURL, let current = FileIdentity(resolved) else { return nil }
        if let identity {
            guard current == identity else { return nil }
        } else if stale && resolved.resolvingSymlinksInPath() == url.resolvingSymlinksInPath() {
            return nil
        }
        return resolved
    }

    /// Исчезновение диска или подмена файла не удаляет ссылку.
    public func resolvingReference() -> ShelfItem {
        guard let resolved = verifiedURL() else { return self }
        if resolved != url || identity == nil {
            var item = ShelfItem(url: resolved)
            item.stackID = stackID
            item.capturedAt = capturedAt
            item.added = added
            item.screenshot = screenshot ?? item.screenshot
            item.setPinned(isPinned)
            return item
        }
        return self
    }
}

/// Ручное добавление не вытесняет ссылки. Автосбор заменяет только незакреплённые снимки.
public struct ShelfModule: ConsoleModule {
    public let id = ConsoleModuleID.shelf
    public let title = "Библиотека"
    public let accent: UInt32 = 0x5E5CE6
    public private(set) var items: [ShelfItem] = []

    public static let capacity = 50
    public static let seriesInterval: TimeInterval = 60

    public init() {}

    public static var storageURL: URL { PulsePaths.supportDirectory.appending(path: "shelf.json") }

    public static func load(from url: URL = storageURL) -> ShelfModule {
        var shelf = ShelfModule()
        guard let data = try? Data(contentsOf: url) else { return shelf }
        if let items = try? JSONDecoder().decode([ShelfItem].self, from: data) {
            shelf.restore(items.map { $0.resolvingReference() })
        } else if let urls = try? JSONDecoder().decode([URL].self, from: data) {
            // Совместимость с первой версией полки; внешний диск может быть отключён.
            shelf.restore(urls.filter(\.isFileURL).map(ShelfItem.init(url:)))
        }
        return shelf
    }

    public func save(to url: URL = storageURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(items)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func priority(now: Date) -> ConsolePriority? {
        items.isEmpty ? nil : .shelf
    }

    public func capsule(now: Date) -> CapsuleContent {
        let count = items.count
        let text = "\(count) \(HumanTime.plural(count, "файл", "файла", "файлов"))"
        return CapsuleContent(rings: [], label: text, text: text, icon: "folder-with-files")
    }

    public mutating func add(_ urls: [URL]) -> [ToolSignal] {
        var seen = Set(items.map { $0.url.resolvingSymlinksInPath() })
        let start = items.count
        for url in urls where url.isFileURL {
            guard items.count < Self.capacity else { break }
            guard seen.insert(url.resolvingSymlinksInPath()).inserted else { continue }
            items.append(ShelfItem(url: url))
        }
        guard items.count > start else { return [] }
        groupNewCaptures(startingAt: start)
        return [.shelfChanged]
    }

    /// Наблюдатель передаёт снимки от старых к новым. Сначала проверяем всю пачку:
    /// дубликат или исчезнувший файл не должен освободить место за счёт старой ссылки.
    public mutating func addScreenshots(_ urls: [URL]) -> [ToolSignal] {
        var seen = Set(items.map { $0.url.resolvingSymlinksInPath() })
        let fresh = urls.filter {
            ShelfFileState.isScreenshot($0) && seen.insert($0.resolvingSymlinksInPath()).inserted
        }
        guard !fresh.isEmpty else { return [] }
        let candidates = items.indices.filter { !items[$0].isPinned && items[$0].isScreenshot }
            .sorted { items[$0].addedAt < items[$1].addedAt }
        let slots = Self.capacity - (items.count - candidates.count)
        guard slots > 0 else { return [] }
        let incoming = fresh.suffix(slots).map { ShelfItem(url: $0, screenshot: true) }
        let excess = items.count + incoming.count - Self.capacity
        if excess > 0 { remove(candidates.prefix(excess).map { items[$0].url }) }
        let start = items.count
        items.append(contentsOf: incoming)
        groupNewCaptures(startingAt: start)
        return [.shelfChanged]
    }

    /// Сравниваем соседние моменты съёмки, в том числе на границе двух пакетов Finder.
    /// Ручные стопки и старые записи без времени съёмки не перестраиваем.
    private mutating func groupNewCaptures(startingAt start: Int) {
        guard items[start...].contains(where: { $0.capturedAt != nil }) else { return }
        let sorted = items.indices.filter { items[$0].capturedAt != nil && !items[$0].isPinned }
            .sorted { items[$0].capturedAt! < items[$1].capturedAt! }
        var run: [Int] = []
        func finish(_ run: [Int], in items: inout [ShelfItem]) {
            guard run.count > 1, run.contains(where: { $0 >= start }) else { return }
            let id = run.compactMap { items[$0].stackID }.first ?? UUID()
            for index in run { items[index].stackID = id }
        }
        for index in sorted {
            if let previous = run.last,
               items[index].capturedAt!.timeIntervalSince(items[previous].capturedAt!) > Self.seriesInterval {
                finish(run, in: &items)
                run.removeAll(keepingCapacity: true)
            }
            run.append(index)
        }
        finish(run, in: &items)
    }

    public mutating func remove(_ url: URL) {
        remove([url])
    }

    public mutating func remove(_ urls: [URL]) {
        let gone = Set(urls)
        items.removeAll { gone.contains($0.url) }
        normalizeStacks()
    }

    public mutating func clear() {
        items.removeAll()
    }

    /// Новый файл занимает прежнее место; уже существующая ссылка не дублируется.
    @discardableResult
    public mutating func replace(_ old: URL, with new: URL) -> Bool {
        guard new.isFileURL, let index = items.firstIndex(where: { $0.url == old }),
              old != new || items[index].verifiedURL() == nil else { return false }
        let canonical = new.resolvingSymlinksInPath()
        let pinned = items[index].isPinned || items.contains { $0.url.resolvingSymlinksInPath() == canonical && $0.isPinned }
        let added = items[index].added
        let stack = items[index].stackID
        items[index] = ShelfItem(url: new)
        items[index].capturedAt = nil
        if items[index].isImage { items[index].stackID = stack }
        items[index].setPinned(pinned)
        items[index].added = added
        items = items.enumerated().filter { $0.offset == index || $0.element.url.resolvingSymlinksInPath() != canonical }.map(\.element)
        normalizeStacks()
        return true
    }

    /// Восстановление истории: порядок и метаданные сохраняются, оригиналы не меняются.
    public mutating func restore(_ saved: [ShelfItem]) {
        var restored: [ShelfItem] = []
        var indices: [URL: Int] = [:]
        for item in saved where item.url.isFileURL {
            let key = item.url.resolvingSymlinksInPath()
            if let index = indices[key] {
                if item.isPinned { restored[index].setPinned(true) }
            } else {
                indices[key] = restored.count
                restored.append(item)
            }
        }
        items = restored
        normalizeStacks()
    }

    /// Закреплённые первыми, остальная часть сохраняет ручной порядок.
    public var displayItems: [ShelfItem] {
        let reversed = Array(items.reversed())
        return reversed.filter(\.isPinned) + reversed.filter { !$0.isPinned }
    }

    public mutating func pin(_ urls: [URL], value: Bool) {
        for index in items.indices where urls.contains(items[index].url) { items[index].setPinned(value) }
    }

    /// Стопка существует только пока у неё есть хотя бы две картинки.
    private mutating func normalizeStacks() {
        let counts = Dictionary(grouping: items.filter(\.isImage), by: \.stackID).mapValues(\.count)
        for i in items.indices where items[i].stackID != nil {
            if !items[i].isImage || counts[items[i].stackID, default: 0] < 2 { items[i].stackID = nil }
        }
    }

    public func canStack(_ urls: [URL], on target: URL) -> Bool {
        let moving = Set(urls)
        guard !moving.isEmpty, !moving.contains(target),
              let front = items.first(where: { $0.url == target }), front.isImage else { return false }
        return items.filter { moving.contains($0.url) && $0.isImage && $0.isPinned == front.isPinned }.count == moving.count
    }

    public mutating func stack(_ urls: [URL], on target: URL) {
        guard canStack(urls, on: target) else { return }
        let id = items.first { $0.url == target }?.stackID ?? UUID()
        let involved = Set(urls + [target])
        let groups = Set(items.filter { involved.contains($0.url) }.compactMap(\.stackID))
        for i in items.indices where involved.contains(items[i].url) || items[i].stackID.map(groups.contains) == true {
            items[i].capturedAt = nil
        }
        move(urls, before: target)
        for i in items.indices where items[i].url == target || urls.contains(items[i].url) {
            items[i].stackID = id
        }
        normalizeStacks()
    }

    public mutating func unstack(_ urls: [URL]) {
        let groups = Set(items.filter { urls.contains($0.url) }.compactMap(\.stackID))
        for i in items.indices where items[i].stackID.map(groups.contains) == true {
            items[i].capturedAt = nil
            if urls.contains(items[i].url) { items[i].stackID = nil }
        }
        normalizeStacks()
    }

    public mutating func tick(now: Date) -> [ToolSignal] { [] }
}

/// Выделение файлов: как в Finder. Клик — один файл, ⌘ — добавить или убрать, ⇧ — диапазон от последнего клика.
public struct ShelfSelection: Equatable, Sendable {
    public private(set) var urls: Set<URL> = []
    private var anchor: URL?
    public private(set) var focused: URL?

    public init() {}

    public var count: Int { urls.count }
    public var isEmpty: Bool { urls.isEmpty }

    public func contains(_ url: URL) -> Bool { urls.contains(url) }

    public mutating func click(_ url: URL, order: [URL], command: Bool = false, shift: Bool = false) {
        focused = url
        if shift, let anchor, let from = order.firstIndex(of: anchor), let to = order.firstIndex(of: url) {
            urls = Set(order[min(from, to)...max(from, to)])
            return
        }
        if command {
            if urls.remove(url) == nil { urls.insert(url) }
        } else {
            urls = [url]
        }
        anchor = url
    }

    public mutating func selectAll(_ order: [URL]) {
        urls = Set(order)
        anchor = order.first
        focused = order.first
    }

    /// Рамка мышью: выбрано то, что она задела сейчас.
    public mutating func replace(with touched: Set<URL>) {
        urls = touched
    }

    public mutating func clear() {
        urls = []
        anchor = nil
        focused = nil
    }

    /// Файлов не стало — выделение их не помнит.
    public mutating func keep(only order: [URL]) {
        urls.formIntersection(order)
        if let anchor, !order.contains(anchor) { self.anchor = nil }
        if let focused, !order.contains(focused) { self.focused = order.first(where: urls.contains) }
    }

    /// Стрелки идут по существующей сетке; Shift сохраняет начало диапазона.
    public mutating func move(by step: Int, order: [URL], extending: Bool = false) {
        guard !order.isEmpty else { return }
        let current = focused.flatMap { order.firstIndex(of: $0) }
        let index = current.map { min(order.count - 1, max(0, $0 + step)) } ?? (step < 0 ? order.count - 1 : 0)
        click(order[index], order: order, shift: extending)
    }

    /// Что уносит перетаскивание: всё выбранное, если потянули за выбранный файл, иначе только его.
    public func dragged(from url: URL, order: [URL]) -> [URL] {
        urls.contains(url) ? order.filter(urls.contains) : [url]
    }
}

/// Вид файла на полке: по расширению, содержимое не читается.
public enum ShelfFileKind: Sendable, Equatable {
    case image, pdf, archive, presentation, document, spreadsheet, other

    public init(name: String) {
        switch (name as NSString).pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "gif", "heic", "heif", "tif", "tiff", "webp", "bmp", "svg":
            self = .image
        case "pdf":
            self = .pdf
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "dmg":
            self = .archive
        case "key", "ppt", "pptx", "odp":
            self = .presentation
        case "doc", "docx", "pages", "rtf", "txt", "md", "odt":
            self = .document
        case "xls", "xlsx", "numbers", "csv", "ods":
            self = .spreadsheet
        default:
            self = .other
        }
    }

    /// Метка на листе: расширение, не длиннее четырёх букв. Нет расширения — нет метки.
    public static func badge(name: String) -> String? {
        let suffix = (name as NSString).pathExtension.uppercased()
        guard !suffix.isEmpty, suffix.count <= 4 else { return nil }
        return suffix
    }
}
