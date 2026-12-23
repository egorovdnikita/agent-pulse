import AgentPulseCore
import AppKit
import Carbon.HIToolbox

@MainActor
final class ShelfImageCopy {
    private var monitor: Any?
    private var pending: Task<Void, Never>?
    private var baseline: Int?

    func start(console: ConsoleModel) {
        stop()
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self, weak console] event in
            MainActor.assumeIsolated {
                guard let self, let console else { return }
                self.receive(event, board: .general, console: console)
            }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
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
            baseline = flags == [.command, .shift] ? board.changeCount : nil
            return
        }
        guard !event.isARepeat else { return }
        pending?.cancel()
        guard flags == [.command, .shift], event.keyCode == kVK_ANSI_C,
              let before = baseline, console.acceptsShelfFiles else {
            baseline = nil
            return
        }
        pending = Task { [weak self, weak console] in
            for _ in 0..<60 {
                guard !Task.isCancelled, let console, console.acceptsShelfFiles else { return }
                let count = board.changeCount
                if count != before, let types = board.types, !types.isEmpty {
                    if self?.baseline == before { self?.baseline = count }
                    guard let data = Self.png(board, types: types), board.changeCount == count,
                          !Task.isCancelled else { return }
                    let url = directory.appending(path: "\(UUID().uuidString).png")
                    do {
                        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                               attributes: [.posixPermissions: 0o700])
                        guard FileManager.default.createFile(atPath: url.path, contents: data,
                                                            attributes: [.posixPermissions: 0o600]) else { return }
                        console.addToShelf([url])
                    } catch { return }
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private static func png(_ board: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Data? {
        guard !types.contains(.init("org.nspasteboard.ConcealedType")),
              !types.contains(.init("org.nspasteboard.TransientType")) else { return nil }
        for type: NSPasteboard.PasteboardType in [.png, .tiff, .init("public.jpeg")] where types.contains(type) {
            guard let data = board.data(forType: type), let image = NSBitmapImageRep(data: data) else { continue }
            if type == .png && data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) { return data }
            return image.representation(using: .png, properties: [:])
        }
        return nil
    }
}
