import Darwin
import Foundation
import Testing
@testable import AgentPulseCore

@Suite struct ShelfScreenshotTests {
    @Test func adjacentIntervalsSurviveReloadAndRespectManualEdits() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let urls = try [0, 60, 120, 179, 240, 241, 242].map { offset in
            let url = try screenshot(in: root, named: "shot-\(offset).png")
            try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(offset))], ofItemAtPath: url.path)
            return url
        }
        let reference = root.appending(path: "regular.png")
        try Data().write(to: reference)
        var shelf = ShelfModule()
        _ = shelf.add([urls[0], reference, urls[1]])
        _ = shelf.add(Array(urls[2...5]))
        let store = root.appending(path: "shelf.json")
        try shelf.save(to: store)
        shelf = ShelfModule.load(from: store)
        let first = try #require(shelf.items.first?.stackID)
        #expect(shelf.items.filter { $0.stackID == first }.map(\.url) == Array(urls.prefix(4)))
        #expect(shelf.items[1].stackID == nil)
        let second = try #require(shelf.items.last?.stackID)
        #expect(second != first && shelf.items[5].stackID == second)
        shelf.unstack([urls[4]])
        try shelf.save(to: store)
        shelf = ShelfModule.load(from: store)
        _ = shelf.add([urls[6]])
        #expect(shelf.items.suffix(3).allSatisfy { $0.stackID == nil })
    }

    @Test func automaticBatchRestoresCapacityWithoutTouchingProtectedFiles() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let shots = try (0..<38).map { try screenshot(in: root, named: "\($0).png") }
        let docs = (0..<23).map { root.appending(path: "\($0).pdf") }
        var shelf = ShelfModule()
        shelf.restore((docs + shots.prefix(35)).map(ShelfItem.init(url:)))
        shelf.pin([shots[0]], value: true)
        #expect(shelf.addScreenshots([shots[1], docs[0]]).isEmpty)
        #expect(shelf.items.count == 58)
        shelf.bringToFront([shots[1]])
        _ = shelf.addScreenshots(Array(shots.suffix(3)) + [shots[37]])
        #expect(shelf.items.count == 50)
        #expect(Set(shelf.items.map(\.url)) == Set(docs + [shots[0]] + shots.dropFirst(12)))
        #expect(shelf.items.last?.url == shots.last)
        #expect(shots.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        shelf.pin(shots, value: true)
        #expect(shelf.addScreenshots([shots[1]]).isEmpty)
        #expect(shelf.items.count == 50)
    }

    @Test func manualAdditionNeverEvictsOrTruncatesLegacyReferences() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try screenshot(in: root, named: "first.png")
        let incoming = try screenshot(in: root, named: "new.png")
        let urls = [first] + (1..<ShelfModule.capacity).map { root.appending(path: "\($0).pdf") }
        var shelf = ShelfModule()
        _ = shelf.add(urls)
        #expect(shelf.add([incoming]).isEmpty)
        #expect(shelf.items.map(\.url) == urls)
        let store = root.appending(path: "legacy.json")
        try JSONEncoder().encode(urls + [incoming]).write(to: store)
        let restored = ShelfModule.load(from: store)
        #expect(restored.items.map(\.url) == urls + [incoming])
        #expect(FileManager.default.fileExists(atPath: first.path))
    }

    private func screenshot(in root: URL, named name: String) throws -> URL {
        let url = root.appending(path: name)
        try Data().write(to: url)
        var marker: UInt8 = 1
        try #require(setxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", &marker, 1, 0, 0) == 0)
        return url
    }
}
