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
        let urls = (1...(ShelfModule.capacity - 2)).map { folder.appending(path: "shot-\($0).png") }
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
        for _ in 0..<60 where model.shelfPreviews.count < 9 {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(model.shelfPreviews.count == 9)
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
        try #require(model.shelfPages == 5)
        let order = model.shelfOrder
        func wheel(_ index: Int, shift: Bool, x: CGFloat = 0, y: CGFloat = 0) {
            let center = model.fanLayout.centers[index]
            let location = CGPoint(x: ConsoleLayout.overshoot + center.x * model.fanScale,
                                   y: model.libraryHeight - center.y * model.fanScale)
            panel.scrollShelf(at: location, shift: shift, x: x, y: y, inverted: false,
                              precise: false, began: false, time: 0)
        }
        model.clickShelf(order[0], flags: [])
        wheel(2, shift: true, x: -1)
        #expect(model.visibleShelfCards.map(\.url) == [1,2,3,4,5,10,6,7,8,9].map { order[$0] })
        let from = model.fanLayout.centers[1].x * model.fanScale
        let to = model.fanLayout.centers[0].x * model.fanScale
        var positions: [CGFloat] = []
        for _ in 0..<25 {
            try await Task.sleep(for: .milliseconds(16))
            if let frame = model.shelfFrames[order[1]] { positions.append(frame.midX) }
        }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            #expect(positions.contains { $0 > from + 1 && $0 < to - 1 })
        }
        let end = try #require(positions.last)
        #expect(abs(end - to) < 1)
        wheel(8, shift: true, y: -1)
        #expect(model.visibleShelfCards.map(\.url) == [1,2,3,4,5,10,7,8,9,11].map { order[$0] })
        #expect(model.shelfSelection.urls == [order[0]])
        wheel(2, shift: true, x: 1)
        #expect(model.visibleShelfCards.map(\.url) == [0,1,2,3,4,5,7,8,9,11].map { order[$0] })
        wheel(8, shift: false, y: -1)
        #expect(model.visibleShelfCards.map(\.url) == Array(order[10..<20]))
        var cards: [ShelfDragView] = []
        for page in Array(0..<model.shelfPages) + [0] {
            model.turnShelf(to: page)
            let expectedURLs = model.visibleShelfCards.map(\.url)
            for _ in 0..<50 {
                try await Task.sleep(for: .milliseconds(20))
                let views = descendants(host).compactMap { $0 as? ShelfDragView }
                cards = expectedURLs.compactMap { url in views.first { $0.url == url } }
                if cards.count == ShelfFan.pageSize && views.count == cards.count { break }
            }
            try #require(cards.count == ShelfFan.pageSize)
            #expect(model.shelfPreviews.count <= ShelfFan.pageSize)
            // Геометрия от нижней границы. Сверху у NSPanel есть запас для пружины.
            let fanTop = model.libraryHeight
            for (index, card) in cards.enumerated() {
                let expected = model.shelfOrder[page * ShelfFan.pageSize + index]
                let rect = card.convert(card.bounds, to: nil)
                let center = model.fanLayout.centers[index]
                #expect(abs(rect.midX - ConsoleLayout.overshoot - center.x * model.fanScale) <= 1)
                #expect(abs(rect.midY - (fanTop - center.y * model.fanScale)) <= 1)
                #expect(panel.frame.minY + rect.minY >= NSScreen.main!.visibleFrame.minY + ShelfFan.clearance - 1)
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
        }
        // Внешний drop на заполненную библиотеку не обещает копирование.
        #expect(cards[0].draggingEntered(drop).isEmpty)
        #expect(!cards[0].performDragOperation(drop))
        let last = model.shelfOrder.last!
        model.clickShelf(last, flags: .command)
        #expect(cards[9].payload?() == [model.shelfOrder[9], last])
        model.selectAllShelf()
        // Проводим нажатие через окно и проверяем порог drag до передачи управления macOS.
        let source = cards[3]
        let sourceRect = source.convert(source.bounds, to: nil)
        func event(_ type: NSEvent.EventType, dx: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: NSPoint(x: sourceRect.midX + dx, y: sourceRect.midY),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        panel.sendEvent(event(.leftMouseDown, dx: 0))
        #expect(source.prepareDrag(with: event(.leftMouseDragged, dx: 2)).isEmpty)
        let items = source.prepareDrag(with: event(.leftMouseDragged, dx: 8))
        #expect(items.compactMap { ($0.item as? NSURL)?.path } == model.shelfOrder.map(\.path))
        panel.sendEvent(event(.leftMouseUp, dx: 8))
        #expect(model.shelfSelection.count == ShelfModule.capacity)
        model.clearShelfSelection()
        let front = model.shelfOrder[2], back = model.shelfOrder[3]
        let targetPoint = panel.convertPoint(toScreen: NSPoint(x: sourceRect.midX, y: sourceRect.midY))
        let gap = panel.convertPoint(toScreen: NSPoint(x: 2, y: panel.frame.height - 2))
        panel.routeShelfDrag(at: gap, files: [front], throughCards: false)
        #expect(panel.ignoresMouseEvents)
        panel.place(on: NSScreen.main!, anchor: .bottomRight)
        #expect(panel.ignoresMouseEvents)
        panel.routeShelfDrag(at: targetPoint, files: [front], throughCards: false)
        #expect(!panel.ignoresMouseEvents)
        panel.routeShelfDrag(at: targetPoint, files: [front], throughCards: true)
        #expect(panel.ignoresMouseEvents && panel.alphaValue == 0)
        panel.routeShelfDrag(at: targetPoint, files: [front], throughCards: false)
        #expect(!panel.ignoresMouseEvents && panel.alphaValue == 1)
        panel.routeShelfDrag(at: targetPoint, files: [back], throughCards: false)
        #expect(panel.ignoresMouseEvents)
        panel.endShelfDrag()
        #expect(!panel.ignoresMouseEvents && panel.alphaValue == 1 && model.expanded)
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
        #expect(model.libraryHeight == ShelfFan.layout(for: 2).size.height * CGFloat(model.fanScale))
        try await Task.sleep(for: .milliseconds(150))
        let inside = descendants(host).compactMap { $0 as? ShelfDragView }
        #expect(inside.count == 2)
        #expect(inside.first(where: { $0.url == back })?.payload?() == [back])
    }
}


/// Внешний drag с отдельной доской. Системный буфер обмена не затрагивается.
@MainActor final class FinderDrop: NSObject, NSDraggingInfo {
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
