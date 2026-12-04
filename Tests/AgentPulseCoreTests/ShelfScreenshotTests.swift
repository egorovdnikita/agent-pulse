import Darwin
import Foundation
import Testing
@testable import AgentPulseCore

@Suite struct ShelfScreenshotTests {
    @Test func fullLibraryRotatesOldestScreenshotAfterManualSort() throws {
        try withLibrary { root, shelf, urls in
            let pinned = urls[0]
            let oldestUnpinned = urls[1]
            shelf.pin([pinned], value: true)
            shelf.sort(.name)
            let newest = try screenshot(in: root, named: "new.png")

            #expect(shelf.add([newest]) == [.shelfChanged])
            #expect(shelf.items.count == ShelfModule.capacity)
            #expect(Array(shelf.displayItems.prefix(2).map(\.url)) == [pinned, newest])
            #expect(!shelf.items.contains { $0.url == oldestUnpinned })
            #expect(shelf.items.contains { $0.name == "reference.png" })
            #expect(FileManager.default.fileExists(atPath: oldestUnpinned.path))
            #expect(shelf.add([newest]).isEmpty)
        }
    }

    @Test func largeBatchKeepsNewestAndSurvivesReload() throws {
        try withLibrary { root, shelf, urls in
            let incoming = try (0...ShelfModule.capacity).map {
                try screenshot(in: root, named: "batch-\($0).png")
            }
            shelf.pin([urls[0]], value: true)
            #expect(shelf.add(incoming + [incoming[0]]) == [.shelfChanged])
            let expected = [urls[0]] + Array(incoming.suffix(ShelfModule.capacity - 2).reversed())
                + [root.appending(path: "reference.png")]
            #expect(shelf.displayItems.map(\.url) == expected)

            let store = root.appending(path: "shelf.json")
            try shelf.save(to: store)
            try #require(removexattr(incoming[incoming.count - 1].path,
                                     "com.apple.metadata:kMDItemIsScreenCapture", 0) == 0)
            let restored = ShelfModule.load(from: store)
            #expect(restored.displayItems.map(\.url) == expected)
            #expect(restored.displayItems[1].isScreenshot)
        }
    }

    @Test func legacyScreenshotsCanRotateButPinnedOnesCannot() throws {
        try withLibrary { root, shelf, urls in
            let legacy = shelf.items.map { ["url": $0.url.absoluteString] }
            let data = try JSONEncoder().encode(legacy)
            shelf.restore(try JSONDecoder().decode([ShelfItem].self, from: data))
            shelf.pin(urls, value: true)
            let newest = try screenshot(in: root, named: "new.png")
            #expect(shelf.add([newest]).isEmpty)

            shelf.pin([urls[0]], value: false)
            #expect(shelf.add([newest]) == [.shelfChanged])
            #expect(!shelf.items.contains { $0.url == urls[0] })
            #expect(shelf.items.count == ShelfModule.capacity)
        }
    }

    private func withLibrary(
        _ exercise: (URL, inout ShelfModule, [URL]) throws -> Void
    ) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let urls = try (0..<(ShelfModule.capacity - 1)).map {
            try screenshot(in: root, named: "capture-\($0).png")
        }
        let reference = root.appending(path: "reference.png")
        try Data().write(to: reference)
        var shelf = ShelfModule()
        _ = shelf.add([reference] + urls)
        try exercise(root, &shelf, urls)
    }

    private func screenshot(in root: URL, named name: String) throws -> URL {
        let url = root.appending(path: name)
        try Data().write(to: url)
        var marker: UInt8 = 1
        try #require(setxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", &marker, 1, 0, 0) == 0)
        return url
    }
}
