import AgentPulseCore
import AppKit
import Testing
@testable import AgentPulse

@Suite @MainActor struct ShelfStackTests {
    @Test func hiddenReplacementCannotLeaveWithStack() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = (1...5).map { folder.appending(path: "\($0).png") }
        for file in files { try Data("original".utf8).write(to: file) }
        let model = ConsoleModel(promo: true)
        model.addToShelf(files)
        model.stackShelf(Array(files.dropLast()), on: files[4])
        let targets = model.shelfTargets(from: try #require(model.shelfOrder.first))
        try #require(targets.count == 5)
        let old = targets[4], moved = folder.appending(path: "moved.png")
        try FileManager.default.moveItem(at: old, to: moved)
        try Data("unrelated".utf8).write(to: old)
        let tile = ShelfDragView(frame: .zero)
        tile.model = model
        let payload = tile.draggingItems(at: .zero, files: targets)
        #expect(payload.isEmpty || payload.last?.item as? NSURL == moved as NSURL)
        let store = folder.appending(path: "shelf.json")
        try model.shelf.save(to: store)
        let restored = ShelfModule.load(from: store)
        #expect(!restored.items.compactMap { $0.verifiedURL() }.contains(old))
    }

    @Test func centerGroupsEdgesMoveAndExportKeepsOriginals() throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = ["one.png", "two.jpg", "three.png", "note.txt"].map { folder.appending(path: $0) }
        for file in files { try Data(file.lastPathComponent.utf8).write(to: file) }
        let model = ConsoleModel(promo: true)
        model.addToShelf(files + [folder])
        let tile = ShelfDragView(frame: CGRect(x: 0, y: 0, width: 86, height: 104))
        tile.model = model
        tile.url = files[1]
        #expect(tile.destination(for: [folder], x: 43) != .stack)
        #expect(tile.destination(for: [files[3]], x: 43) != .stack)
        #expect(tile.receive([files[0]], x: 84))
        #expect(model.shelfOrder.suffix(2) == [files[0], files[1]])
        #expect(tile.receive([files[0]], x: 2))
        #expect(model.shelfOrder.suffix(2) == [files[1], files[0]])
        #expect(tile.receive([files[0]], x: 43))
        #expect(model.shelfOrder.count == 4)
        #expect(model.shelfTargets() == Array(files.prefix(2)))
        tile.url = files[0]
        #expect(tile.receive([files[2]], x: 43))
        let front = files[2]
        #expect(model.shelfOrder == [folder, files[3], front])
        let exported = tile.draggingItems(at: .zero, files: model.shelfTargets(from: front))
        #expect(exported.map { ($0.item as? NSURL)?.path } == [front.path, files[0].path, files[1].path])
        let store = folder.appending(path: "shelf.json")
        try model.shelf.save(to: store)
        let saved = ShelfModule.load(from: store)
        #expect(saved.items.count == 5)
        #expect(saved.items.compactMap(\.stackID).count == 3)
        #expect(Set(saved.items.compactMap(\.stackID)).count == 1)
        model.openShelfFiles(from: front)
        #expect(model.shelfOrder == [front, files[0], files[1]])
        #expect(tile.destination(for: [front], x: 43) != .stack)
        model.clickShelf(files[1], flags: [])
        #expect(model.shelfTargets() == [files[1]])
        model.removeSelectedFiles()
        #expect(model.shelfOrder.count == 2)
        model.undoShelf()
        #expect(model.shelfOrder.count == 3)
        model.unstackShelf(model.shelfOrder)
        #expect(model.activeStack == nil)
        #expect(model.shelfOrder.count == 5)
        model.undoShelf()
        #expect(model.shelfOrder.count == 3)
        model.redoShelf()
        #expect(model.shelfOrder.count == 5)
        for file in files { #expect(try Data(contentsOf: file) == Data(file.lastPathComponent.utf8)) }
    }
}
