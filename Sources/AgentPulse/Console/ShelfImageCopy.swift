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
        // Начинаем наблюдение сразу, даже если главный поток занят раскладкой веера.
        let name = board.name
        let deadline = ContinuousClock.now + .seconds(10)
        let observer = Task.detached(priority: .userInitiated) {
            await Self.waitForImage(on: name, after: before, until: deadline)
        }
        pending = Task { [weak self, weak console] in
            let observed = await withTaskCancellationHandler {
                await observer.value
            } onCancel: { observer.cancel() }
            guard !Task.isCancelled, let console, console.acceptsShelfFiles else { return }
            if self?.baseline == before { self?.baseline = board.changeCount }
            // Читаем байты только после обработки отмены и повторной проверки записи.
            guard let count = observed, board.changeCount == count,
                  let types = board.types, !Self.isPrivate(types) else { return }
            for type in Self.supported where types.contains(type) {
                guard board.changeCount == count, !Task.isCancelled else { return }
                guard let data = board.data(forType: type) else { continue }
                guard board.changeCount == count else { return }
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
        }
    }

    /// В фоне сверяем только номер и типы. Для новой записи действует прежний
    /// предел 500 мс, а дополнить ту же запись можно до общего срока ожидания.
    nonisolated static func waitForImage(on name: NSPasteboard.Name, after before: Int,
                                         until deadline: ContinuousClock.Instant) async -> Int? {
        let board = NSPasteboard(name: name)
        var intermediateUntil: ContinuousClock.Instant?
        while !Task.isCancelled && ContinuousClock.now < deadline {
            let count = board.changeCount
            if count != before, let types = board.types, !types.isEmpty {
                guard board.changeCount == count, !isPrivate(types) else { return nil }
                if count != before + 1 {
                    guard count == before + 2, let intermediateUntil, .now <= intermediateUntil else { return nil }
                }
                if types.contains(where: supported.contains) { return count }
                guard count == before + 1, !types.contains(where: isFinishedContent) else { return nil }
                if intermediateUntil == nil { intermediateUntil = .now + .milliseconds(500) }
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return nil
    }

    private nonisolated static func isPrivate(_ types: [NSPasteboard.PasteboardType]) -> Bool {
        types.contains(.init("org.nspasteboard.ConcealedType")) || types.contains(.init("org.nspasteboard.TransientType"))
    }

    private nonisolated static let supported: [NSPasteboard.PasteboardType] = [.png, .tiff, .init(UTType.jpeg.identifier),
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
