import AgentPulseCore
import AppKit
import Darwin
import Testing
@testable import AgentPulse

@Suite @MainActor struct ShelfPreviewIntegrationTests {
    @Test func watcherRecoversMissedShotThenRotatesAtCapacity() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func capture(_ name: String) throws -> URL {
            let url = root.appending(path: name)
            try Data().write(to: url)
            var marker: UInt8 = 1
            try #require(setxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", &marker, 1, 0, 0) == 0)
            return url
        }
        let old = try capture("old.png")
        try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: old.path)
        let missed = try capture("missed.png")
        let model = ConsoleModel(promo: true)
        model.addToShelf([old] + (1..<50).map { root.appending(path: "\($0).txt") })
        model.clickShelf(old, flags: [])
        let watcher = ScreenshotWatcher()
        defer { watcher.stop() }
        watcher.start(folder: root, recoverAfter: Date(timeIntervalSince1970: 1_700_000_100)) {
            model.addToShelf($0, automaticScreenshots: true)
        }
        #expect(model.shelf.items.last?.verifiedURL()?.lastPathComponent == missed.lastPathComponent)
        #expect(model.shelfSelection.isEmpty)
        let newest = try capture("new.png")
        for _ in 0..<60 where model.shelf.items.last?.name != newest.lastPathComponent {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(model.shelf.items.count == 50)
        #expect(model.shelfOrder.first?.lastPathComponent == newest.lastPathComponent)
        model.undoShelf()
        #expect(model.shelfOrder.first?.lastPathComponent == missed.lastPathComponent)
        model.redoShelf()
        #expect(model.shelfOrder.first?.lastPathComponent == newest.lastPathComponent)
    }

    @Test func seriesExportsTenOrEightIndependentFiles() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let urls = try (0..<10).map { index in
            // Порядок имён обратный порядку создания.
            let url = root.appending(path: "capture-\(10 - index).png")
            try Data().write(to: url)
            try FileManager.default.setAttributes(
                [.creationDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index * 45))],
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
        model.addToShelf([ordered[9]])
        let newest = ordered[9]
        let all = Array(ordered.reversed())
        try #require(model.shelfOrder == [newest])
        #expect(model.shelfTargets(from: newest) == all)
        model.openShelfFiles(from: newest)
        #expect(model.shelfOrder == all)
        model.selectAllShelf()
        for i in [1, 3] { model.clickShelf(ordered[i], flags: .command) }
        let eight = all.filter { $0 != ordered[1] && $0 != ordered[3] }
        let targets = model.shelfTargets(from: newest)
        #expect(targets == eight)
        let drag = ShelfDragView(frame: .zero).draggingItems(at: .zero, files: targets)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try #require(board.writeObjects(drag.compactMap { $0.item as? NSURL }))
        let received = board.readObjects(forClasses: [NSURL.self]) as? [URL]
        #expect(received == eight)
        model.unstackShelf([ordered[1], ordered[3]])
        #expect(model.stackMembers(newest) == eight)
        model.undoShelf()
        #expect(model.stackMembers(newest) == all)
        model.redoShelf()
        #expect(model.stackMembers(newest) == eight)
        #expect(all.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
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
