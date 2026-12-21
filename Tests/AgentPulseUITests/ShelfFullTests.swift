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
        let urls = (1...18).map { folder.appending(path: "shot-\($0).png") }
        for url in urls { try png.write(to: url) }
        let model = ConsoleModel(promo: true)
        let note = folder.appending(path: "example.txt")
        try Data("Пример".utf8).write(to: note)
        model.addToShelf(urls + [note])
        model.showPanelNow()
        let panel = ConsolePanel(model: model)
        panel.place(on: NSScreen.main!, anchor: .bottomRight)
        panel.expandedChanged(overFullScreen: false)
        defer {
            model.setExpanded(false)
            panel.expandedChanged(overFullScreen: false)
            panel.orderOut(nil)
        }
        for _ in 0..<60 where model.shelfPreviews.count < urls.count {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(model.shelfPreviews.count == urls.count)
        try await Task.sleep(for: .milliseconds(200))
        func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
        let host = panel.contentView!
        // Finder забирает фокус. Бросок на картинку принимает сама карточка.
        panel.resignKey()
        let drop = FinderDrop()
        drop.draggingDestinationWindow = panel
        defer { drop.draggingPasteboard.releaseGlobally() }
        try #require(drop.draggingPasteboard.writeObjects([folder as NSURL]))
        let target = try #require(descendants(host).compactMap { $0 as? ShelfDragView }.first)
        #expect(target.draggingEntered(drop) == .copy)
        #expect(target.draggingUpdated(drop) == .copy)
        #expect(target.prepareForDragOperation(drop))
        #expect(target.performDragOperation(drop))
        #expect(model.expanded && panel.isVisible)
        #expect(model.shelfCards.first?.isDirectory == true)
        #expect(model.shelfOrder.first?.path == folder.path)
        try await Task.sleep(for: .milliseconds(150))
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
            let drag = card.draggingItems(at: .zero, files: card.payload?() ?? [])
            #expect(drag.map { ($0.item as? NSURL)?.path } == [expected.path])
        }
        model.selectAllShelf()
        #expect(cards[3].draggingItems(at: .zero, files: cards[3].payload?() ?? []).count == ShelfModule.capacity)
        model.clearShelfSelection()
        let front = model.shelfOrder[2], back = model.shelfOrder[3]
        #expect(cards[3].receive([front], x: cards[3].bounds.midX))
        try await Task.sleep(for: .milliseconds(150))
        let stack = try #require(descendants(host).compactMap { $0 as? ShelfDragView }.first { $0.url == front })
        let rect = stack.convert(stack.bounds, to: nil)
        let point = NSPoint(x: rect.midX, y: rect.midY)
        #expect(host.hitTest(host.superview!.convert(point, from: nil)) === stack)
        #expect(stack.payload?() == [front, back])
        for count in 1...2 {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                panel.sendEvent(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: count, clickCount: count, pressure: 1)!)
            }
        }
        #expect(model.shelfOrder == [front, back])
        #expect(model.libraryHeight == 242)
        try await Task.sleep(for: .milliseconds(150))
        let inside = descendants(host).compactMap { $0 as? ShelfDragView }
        #expect(inside.count == 2)
        #expect(inside.first(where: { $0.url == back })?.payload?() == [back])
    }
}


/// Внешний drag с отдельной доской. Системный буфер обмена не затрагивается.
@MainActor private final class FinderDrop: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingDestinationWindow: NSWindow?
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation = NSPoint.zero
    var draggedImageLocation = NSPoint.zero
    nonisolated var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber = 1
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?,
        classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}
