import AgentPulseCore
import AppKit
import Testing
@testable import AgentPulse

@Suite @MainActor struct ShelfFullTests {
    @Test func fullPanel() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = NSImage(size: NSSize(width: 800, height: 100), flipped: false) { rect in
            NSColor.systemBlue.setFill(); rect.fill(); return true
        }
        let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        let urls = (1...19).map { folder.appending(path: "shot-\($0).png") }
        for url in urls { try png.write(to: url) }
        let model = ConsoleModel(promo: true)
        model.addToShelf(urls + [folder])
        model.showPanelNow()
        let panel = ConsolePanel(model: model)
        panel.place(on: NSScreen.main!, anchor: .bottomRight)
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        for _ in 0..<60 where model.shelfPreviews.count < urls.count {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(model.shelfPreviews.count == urls.count)
        try await Task.sleep(for: .milliseconds(200))
        func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
        let host = panel.contentView!
        // Проверяем реальный порядок на экране, независимо от порядка NSView.
        let cards = descendants(host).compactMap { $0 as? ShelfDragView }.sorted {
            let a = $0.convert($0.bounds, to: nil), b = $1.convert($1.bounds, to: nil)
            return a.midY == b.midY ? a.minX < b.minX : a.midY > b.midY
        }
        try #require(cards.count == ShelfModule.capacity)
        for (index, card) in cards.enumerated() {
            let expected = model.shelfOrder[index]
            let rect = card.convert(card.bounds, to: nil)
            for p in [NSPoint(x: rect.midX, y: rect.midY), NSPoint(x: rect.midX, y: rect.minY + 12),
                      NSPoint(x: rect.minX + 3, y: rect.midY)] {
                let hit = host.hitTest(host.superview!.convert(p, from: nil))
                #expect(hit === card)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    panel.sendEvent(NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
                }
                #expect(model.shelfSelection.urls == [expected])
            }
            let drag = card.draggingItems(at: .zero)
            #expect(drag.map { ($0.item as? NSURL)?.path } == [expected.path])
        }
        model.selectAllShelf()
        #expect(cards[3].draggingItems(at: .zero).count == ShelfModule.capacity)
    }
}
