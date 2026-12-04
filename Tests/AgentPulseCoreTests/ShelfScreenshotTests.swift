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
