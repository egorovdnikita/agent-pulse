import AgentPulseCore
import AppKit
import Carbon.HIToolbox
import ImageIO
import UniformTypeIdentifiers

@MainActor
final class ShelfImageCopy {
    private var monitor: Any?
    private var localMonitor: Any?
    private var pending: Task<Void, Never>?
    private var baseline: Int?

    func start(console: ConsoleModel) {
        stop()
        let events: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        monitor = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self, weak console] event in
            MainActor.assumeIsolated {
                guard let self, let console else { return }
                self.receive(event, board: .general, console: console)
            }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            if event.type != .flagsChanged { self?.cancelPending() }
            return event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        monitor = nil
        localMonitor = nil
        cancelPending()
    }

    private func cancelPending() {
        pending?.cancel()
        pending = nil
        baseline = nil
    }

    // К моменту доставки глобального события приложение уже могло закончить копирование.
    // При нажатии модификаторов запоминаем только номер изменения.
    func receive(_ event: NSEvent, board: NSPasteboard, console: ConsoleModel,
                 directory: URL = PulsePaths.supportDirectory.appending(path: "Copied Images")) {
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        if event.type == .flagsChanged {
            // Системная команда снимка в буфер может не отдать приложению саму клавишу.
            if flags.isSuperset(of: [.control, .command, .shift]) {
                cancelPending()
                return
            }
            baseline = flags == [.command, .shift] ? board.changeCount : nil
            return
        }
        guard event.type == .keyDown else { cancelPending(); return }
        guard !event.isARepeat else { return }
        // Разрешаем переключение приложения и вставку. Другие команды могут
        // записать в буфер изображение, не связанное с предыдущим ⇧⌘C.
        if event.keyCode == kVK_Tab && (flags == .command || flags == [.command, .shift]) { return }
        if event.keyCode == kVK_ANSI_V && flags == .command { return }
        guard flags == [.command, .shift], event.keyCode == kVK_ANSI_C else {
            if !flags.isDisjoint(with: [.command, .control, .option]) { cancelPending() }
            if flags == [.command, .shift] { baseline = board.changeCount }
            return
        }
        pending?.cancel()
        guard let before = baseline, console.acceptsShelfFiles else {
            baseline = nil
            return
        }
        pending = Task { [weak self, weak console] in
            let deadline = ContinuousClock.now + .seconds(10)
            var intermediate: (count: Int, until: ContinuousClock.Instant)?
            while ContinuousClock.now < deadline {
                guard !Task.isCancelled, let console, console.acceptsShelfFiles else { return }
                let count = board.changeCount
                if count != before, let types = board.types, !types.isEmpty {
                    // Если пропустили целую запись между опросами, происхождение уже неизвестно.
                    if intermediate == nil && count != before + 1 { return }
                    if self?.baseline == before { self?.baseline = count }
                    guard !types.contains(.init("org.nspasteboard.ConcealedType")),
                          !types.contains(.init("org.nspasteboard.TransientType")) else { return }
                    if let intermediate, count != intermediate.count,
                       ContinuousClock.now > intermediate.until || count != intermediate.count + 1 { return }
                    guard types.contains(where: Self.supported.contains) else {
                        // Текст с HTML/RTF тоже завершает копирование. Не ждём следующую картинку.
                        guard !types.contains(where: Self.isFinishedContent) else { return }
                        // Служебный формат может предшествовать PNG. Разрешаем только
                        // одну быструю смену владельца либо дополнение той же записи.
                        if let intermediate, count != intermediate.count { return }
                        if intermediate == nil { intermediate = (count, .now + .milliseconds(500)) }
                        try? await Task.sleep(for: .milliseconds(50))
                        continue
                    }
                    for type in Self.supported where types.contains(type) {
                        guard board.changeCount == count, !Task.isCancelled else { return }
                        guard let data = board.data(forType: type) else { continue }
                        guard board.changeCount == count else { return }
                        // AppKit остаётся на главном акторе. В фон передаём только байты.
                        let worker = Task.detached(priority: .userInitiated) {
                            Self.storeImage(data, in: directory)
                        }
                        let saved = await withTaskCancellationHandler {
                            await worker.value
                        } onCancel: { worker.cancel() }
                        guard let url = saved else { continue }
                        guard !Task.isCancelled, console.acceptsShelfFiles else {
                            await Task.detached { try? FileManager.default.removeItem(at: url) }.value
                            return
                        }
                        console.dropOnShelf([url])
                        return
                    }
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private static let supported: [NSPasteboard.PasteboardType] = [.png, .tiff, .init(UTType.jpeg.identifier),
        .init(UTType.heic.identifier), .init(UTType.webP.identifier), .init(UTType.gif.identifier)]

    private nonisolated static func isFinishedContent(_ type: NSPasteboard.PasteboardType) -> Bool {
        guard let kind = UTType(type.rawValue) else { return false }
        return kind.conforms(to: .text) || kind.conforms(to: .url) || kind.conforms(to: .content)
    }

    nonisolated static func storeImage(_ data: Data, in directory: URL) -> URL? {
        guard !Task.isCancelled, let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let png: Data
        if CGImageSourceGetType(source) as String? == UTType.png.identifier {
            png = data
        } else {
            let buffer = NSMutableData()
            guard let output = CGImageDestinationCreateWithData(buffer, UTType.png.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(output, image, nil)
            guard CGImageDestinationFinalize(output) else { return nil }
            png = buffer as Data
        }
        guard !Task.isCancelled else { return nil }
        let url = directory.appending(path: "\(UUID().uuidString).png")
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
            guard manager.createFile(atPath: url.path, contents: png,
                                     attributes: [.posixPermissions: 0o600]) else { return nil }
            return url
        } catch { return nil }
    }
}
