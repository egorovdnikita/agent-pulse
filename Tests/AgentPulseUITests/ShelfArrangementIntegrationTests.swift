import AgentPulseCore
import AppKit
import Testing
@testable import AgentPulse

@Suite @MainActor struct ShelfArrangementIntegrationTests {
    @Test func rangeAfterColumnScrollExcludesHiddenFiles() throws {
        _ = NSApplication.shared
        let model = ConsoleModel(promo: true)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = (1...50).map { root.appending(path: "\($0).txt") }
        for file in files { try Data().write(to: file) }
        model.addToShelf(files)
        let order = model.shelfOrder
        model.clickShelf(order[9], flags: [])
        model.turnShelf(to: 1)
        model.clickShelf(order[11], flags: .shift)
        #expect(model.shelfTargets() == Array(order[9...11]))
        model.turnShelf(to: 0)
        model.clickShelf(order[0], flags: [])
        for _ in 0..<39 { model.scrollShelf(.inner, by: 1) }
        model.scrollShelf(.outer, by: 1)
        let visible = model.visibleShelfCards.map(\.url)
        try #require(visible == [1, 2, 3, 4, 5, 49, 45, 46, 47, 48].map { order[$0] })
        model.clickShelf(visible[4], flags: .shift)
        #expect(model.shelfTargets() == [visible[4]])
        model.clickShelf(visible[4], flags: [])
        model.clickShelf(visible[5], flags: .shift)
        let pair = [visible[4], visible[5]]
        #expect(model.verifiedShelfFiles(model.shelfTargets()) == pair)
        #expect(model.shelfTargets(from: visible[5]) == pair)
        model.clickShelf(visible[6], flags: [])
        model.clickShelf(visible[4], flags: .shift)
        #expect(model.shelfSelection.urls == Set(visible[4...6]))
        model.selectAllShelf()
        #expect(model.shelfTargets() == order)
        model.clickShelf(visible[4], flags: [])
        model.moveShelfSelection(by: 1, extending: true)
        try #require(model.shelfSelection.urls == Set(pair))
        model.removeSelectedFiles()
        #expect(model.shelfOrder == order.filter { !pair.contains($0) })
    }

    @Test func arrangementHistoryAndSelectionUseSameOrder() {
        _ = NSApplication.shared
        let model = ConsoleModel(promo: true)
        let urls = ["c.txt", "a.txt", "b.txt"].map { URL(fileURLWithPath: "/tmp/pulse-example/" + $0) }
        model.addToShelf(urls)
        model.clickShelf(urls[0], flags: [])
        model.pinShelfFiles(from: urls[0])
        #expect(model.shelfOrder.first == urls[0])
        model.sortShelf(.name)
        #expect(model.shelfOrder == [urls[0], urls[1], urls[2]])
        model.undoShelf()
        #expect(model.shelfOrder == [urls[0], urls[2], urls[1]])
        model.undoShelf()
        #expect(model.shelfOrder == Array(urls.reversed()))
        model.redoShelf()
        #expect(model.shelfOrder.first == urls[0])
        #expect(model.shelfSelection.contains(urls[0]))
    }
    @Test func staleMenuDoesNotAddEmptyUndoStep() {
        let model = ConsoleModel(promo: true)
        model.addToShelf([URL(fileURLWithPath: "/tmp/pulse-example/existing.txt")])
        model.pinShelfFiles(from: URL(fileURLWithPath: "/tmp/pulse-example/missing.txt"))
        model.undoShelf()
        #expect(model.shelf.items.isEmpty)
    }
    @Test func mixedPinActionMatchesActualChange() {
        let model = ConsoleModel(promo: true)
        let urls = ["a", "b"].map { URL(fileURLWithPath: "/tmp/pulse-example/" + $0) }
        model.addToShelf(urls); model.pinShelfFiles(from: urls[0]); model.selectAllShelf()
        #expect(model.shelfPinActionTitle(from: urls[0]) == "Закрепить")
        model.pinShelfFiles(from: urls[0])
        let allPinned = model.shelf.items.allSatisfy { $0.isPinned }
        #expect(allPinned)
        #expect(model.shelfPinActionTitle(from: urls[1]) == "Открепить")
    }
    @Test func searchingFollowsVisibleOrderAndResetsAfterArrow() {
        let model = ConsoleModel(promo: true)
        let urls = ["Доклад.md", "Договор.pdf", "Файл.txt"].map { URL(fileURLWithPath: "/tmp/pulse-example/" + $0) }
        model.addToShelf(urls)
        _ = model.searchShelf("До")
        #expect(model.shelfSelection.focused == urls[1])
        model.moveShelfSelection(by: 1, extending: false)
        _ = model.searchShelf("Файл")
        #expect(model.shelfSelection.focused == urls[2])
    }
}
