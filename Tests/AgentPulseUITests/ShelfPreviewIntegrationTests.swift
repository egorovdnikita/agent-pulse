import AgentPulseCore
import AppKit
import Darwin
import Testing
@testable import AgentPulse

@Suite @MainActor struct ShelfPreviewIntegrationTests {
    @Test func screenshotRotationUpdatesSelectionAndUndo() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let urls = try (0...ShelfModule.capacity).map { index in
            // Порядок имён обратный порядку создания.
            let url = root.appending(path: "capture-\(ShelfModule.capacity - index).png")
            try Data().write(to: url)
            try FileManager.default.setAttributes(
                [.creationDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index))],
                ofItemAtPath: url.path
            )
            var marker: UInt8 = 1
            try #require(setxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", &marker, 1, 0, 0) == 0)
            return url
        }
        let ordered = ScreenshotWatcher.chronologicalOrder(Set(urls))
        #expect(ordered == urls)
        let model = ConsoleModel(promo: true)
        model.addToShelf(Array(ordered.dropLast()))
        model.clickShelf(urls[0], flags: [])
        let previous = model.shelfOrder

        model.addToShelf([urls[ShelfModule.capacity]])
        #expect(model.shelfOrder == Array(urls.dropFirst().reversed()))
        #expect(model.shelfSelection.isEmpty)

        model.undoShelf()
        #expect(model.shelfOrder == previous)
        model.redoShelf()
        #expect(model.shelfOrder == Array(urls.dropFirst().reversed()))
    }

    @Test func previewContainsAllAvailableFilesStartingAtSelection() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let urls = ["a.txt", "missing.txt", "b.txt"].map { root.appendingPathComponent($0) }
        try Data("Пример".utf8).write(to: urls[0]); try Data("Пример".utf8).write(to: urls[2])
        let model = ConsoleModel(promo: true)
        model.addToShelf(urls); model.clickShelf(urls[0], flags: [])
        var captured: [URL] = []; var index = -1; var toggle = false
        model.onShelfPreview = { captured = $0; index = $1; toggle = $2 }
        model.previewShelfFiles()
        #expect(captured == [urls[2], urls[0]])
        #expect(index == 1)
        #expect(toggle)
        model.previewShelfFiles(from: urls[2])
        #expect(index == 0)
        #expect(!toggle)
    }
}
