import AgentPulseCore
import AppKit
import SwiftUI
import Testing
@testable import AgentPulse

@Suite @MainActor struct ShelfRevealTests {
    @Test func badgeWidthFollowsRemainingDigits() {
        let model = ConsoleModel(promo: true)
        #expect(model.badgeWidth == 54)
        for (remaining, width) in [(100, 72), (99, 63), (10, 63), (9, 54), (0, 54)] {
            model.ingest(.init(service: .codex, windows: [
                .init(kind: .week, usedPercent: Double(100 - remaining), resetsAt: nil)
            ], at: Date()))
            #expect(model.badgeWidth == CGFloat(width))
        }
    }

    @Test func clickAreaIncludesMarginsAroundMascotAndBadge() {
        let area = MascotControl.clickArea(center: .zero, diameter: 52)
        #expect(area.contains(CGPoint(x: -56, y: 41)))
        #expect(area.contains(CGPoint(x: 56, y: -56)))
        #expect(!area.contains(CGPoint(x: 58, y: 0)))
        #expect(!area.contains(CGPoint(x: 0, y: 43)))
    }

    @Test func badgeKeepsWeekWhenFilesArrive() throws {
        let model = ConsoleModel(promo: true)
        let now = Date()
        model.ingest(LimitSnapshot(service: .codex, windows: [
            LimitWindow(kind: .week, usedPercent: 37, resetsAt: now.addingTimeInterval(86000))
        ], at: now))
        #expect(model.weeklyRing?.figure == "63%")
        let width = model.badgeWidth
        #expect(model.showsBadge)
        model.addToShelf([URL(filePath: "/tmp/\(UUID()).pdf")])
        #expect(model.badgeWidth == width)
        #expect(model.shelf.items.count == 1)
        model.limitsEnabled = false
        #expect(!model.showsBadge)
        model.limitsEnabled = true
        #expect(model.weeklyRing?.figure == "63%")
        for d: CGFloat in [40, 52, 72] {
            #expect(model.badgeWidth <= MascotView.boxSize(d))
            let badge = MascotBadge(model: model)
            let edge = MascotBadge.offset(d) + MascotBadge.height / 2
            #expect(edge <= MascotView.boxSize(d) / 2)
            #expect(edge == d / 2 + 22)
            #expect(MascotBadge.offset(d) - MascotBadge.height / 2 == d / 2 - 6)
            #expect(MascotBadge.inset == 6.5)
            #expect(badge.contains(CGPoint(x: 0, y: -edge + 1), center: .zero, diameter: d))
            #expect(!badge.contains(CGPoint(x: 0, y: -edge - 1), center: .zero, diameter: d))
        }
    }

    @Test func emptyMascotAndGlassStayClosedUntilFirstDrop() async throws {
        _ = NSApplication.shared
        let model = ConsoleModel(promo: true)
        let view = MascotControl(animator: MascotAnimator(), console: model, diameter: 52,
                                 paused: true, lowFrameRate: true, tap: model.toggle, drag: {}, endDrag: {})
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 116, height: 116),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = FirstMouseHostingView(rootView: view.frame(width: 116, height: 116))
        var received = 0
        host.configureShelfDrop(console: model, target: { [weak window] in
            guard let window else { return nil }
            return (window.convertPoint(toScreen: NSPoint(x: 58, y: 58)), 52)
        }, accepted: { received += 1 })
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(100))
        func click(_ y: CGFloat, x: CGFloat = 58) async throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                window.sendEvent(event)
            }
            try await Task.sleep(for: .milliseconds(80))
        }
        try await click(58)
        #expect(!model.expanded && !model.contentShown)
        try await click(12)
        #expect(!model.expanded && !model.canOpenShelf)
        model.setExpanded(true)
        #expect(!model.expanded)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let folder = root.appending(path: "Папка", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "Пример.txt")
        let child = folder.appending(path: "Вложение.txt")
        let original = Data("Не изменять".utf8)
        for url in [file, child] { try original.write(to: url) }
        func drop(_ url: URL) throws {
            let drag = FinderDrop()
            drag.draggingDestinationWindow = window
            defer { drag.draggingPasteboard.releaseGlobally() }
            try #require(drag.draggingPasteboard.writeObjects([url as NSURL]))
            drag.draggingLocation = NSPoint(x: 2, y: 110)
            #expect(host.draggingEntered(drag).isEmpty)
            #expect(!host.performDragOperation(drag))
            drag.draggingLocation = NSPoint(x: 58, y: 58)
            #expect(host.draggingEntered(drag) == .copy)
            #expect(host.draggingUpdated(drag) == .copy)
            #expect(host.prepareForDragOperation(drag))
            #expect(host.performDragOperation(drag))
        }
        for first in [file, folder] {
            let second = first == file ? folder : file
            try drop(first)
            #expect(!model.expanded && model.canOpenShelf)
            #expect(model.shelfOrder.map(\.path) == [first.path])
            try await click(94, x: 6)
            #expect(model.expanded)
            try drop(second)
            #expect(model.expanded)
            #expect(model.shelfOrder.map(\.path) == [second.path, first.path])
            #expect(model.shelf.items.first(where: \.isDirectory)?.url.path == folder.path)
            try await click(12)
            #expect(!model.expanded)
            model.setExpanded(true)
            model.removeFromShelf(model.shelfOrder)
            #expect(!model.expanded && model.canUndoEmptyShelf)
        }
        #expect(received == 4)
        for url in [file, child] { #expect(try Data(contentsOf: url) == original) }
        model.undoShelf()
        #expect(model.shelf.items.count == 2 && !model.expanded)
    }

    @Test func adaptiveWindowFollowsCountAndKeepsDragTargets() async throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        let model = ConsoleModel(promo: true)
        let panel = ConsolePanel(model: model)
        let x = screen.visibleFrame.maxX - 70
        let top = screen.visibleFrame.minY - 20
        func place() {
            panel.place(on: screen, anchor: .bottomRight, mascotTop: top, mascotX: x)
        }
        model.onLayoutChange = { place() }
        defer {
            model.onLayoutChange = nil
            model.setExpanded(false)
            panel.expandedChanged(overFullScreen: false)
            panel.orderOut(nil)
        }
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let urls = (1...11).map { root.appending(path: "Тест-\($0).txt") }
        for url in urls { try Data("Pulse".utf8).write(to: url) }
        func cards(in view: NSView) -> [ShelfDragView] {
            if let tile = view as? ShelfDragView { return [tile] }
            return view.subviews.flatMap(cards)
        }
        let host = try #require(panel.contentView)
        for count in [1, 2, 3, 4, 5, 6, 7, 10, 11] {
            model.dropOnShelf(Array(urls.prefix(count)))
            if count == 1 {
                model.toggle()
                panel.expandedChanged(overFullScreen: false)
            }
            if count == 11 { model.turnShelf(to: 1) }
            let visible = count == 11 ? 1 : count
            let layout = ShelfFan.layout(for: visible)
            // SwiftUI может опубликовать конечную геометрию раньше обновления
            // NSView. Проверяем также положение и доступность реальных целей AppKit.
            let order = model.visibleShelfCards.map(\.url)
            func atRest() -> Bool {
                guard model.contentShown, model.shelfFrames.count == visible else { return false }
                host.layoutSubtreeIfNeeded()
                let views = cards(in: host)
                guard views.count == visible, let parent = host.superview else { return false }
                return zip(order, layout.centers).allSatisfy { file, point in
                    guard let rect = model.shelfFrames[file],
                          let tile = views.first(where: { $0.url == file }) else { return false }
                    let x = point.x * model.fanScale, y = point.y * model.fanScale
                    let expected = NSPoint(x: ConsoleLayout.overshoot + x, y: model.libraryHeight - y)
                    let actual = tile.convert(tile.bounds, to: nil)
                    return abs(rect.midX - x) <= 1 && abs(rect.midY - y) <= 1 &&
                           abs(rect.width - ShelfFan.tile.width * model.fanScale) <= 1 &&
                           abs(actual.midX - expected.x) <= 1 && abs(actual.midY - expected.y) <= 1 &&
                           host.hitTest(parent.convert(expected, from: nil)) === tile
                }
            }
            var stable = 0
            for _ in 0..<120 {
                try await Task.sleep(for: .milliseconds(25))
                stable = atRest() ? stable + 1 : 0
                if stable == 2 { break }
            }
            try #require(stable == 2, "Карточки не готовы к перетаскиванию: элементов \(count), видно \(visible), масштаб \(model.fanScale)")
            let tiles = cards(in: host)
            try #require(tiles.count == visible)
            #expect(abs(panel.frame.width - model.panelSize.width) <= 1)
            #expect(abs(panel.frame.height - model.panelSize.height) <= 1)
            for tile in tiles {
                let r = tile.convert(tile.bounds, to: nil)
                let p = NSPoint(x: r.midX, y: r.midY)
                #expect(host.hitTest(host.superview!.convert(p, from: nil)) === tile)
                #expect(panel.frame.minY + r.minY >= screen.visibleFrame.minY + layout.dockGap - 1)
                #expect(panel.frame.maxY - ConsoleLayout.overshoot <= screen.visibleFrame.maxY)
                #expect(panel.frame.minX + r.maxX <= screen.visibleFrame.maxX)
                let file = try #require(tile.url)
                #expect(tile.payload?() == [file])
                if visible == 1 {
                    #expect(abs(panel.frame.minX + r.midX - x) < 1.1)
                    #expect(panel.frame.minY + r.minY - top < 44)
                }
            }
        }
        model.turnShelf(to: 0)
        #expect(model.visibleShelfCards.count == 10)
    }

    @Test func outsideClickClosesStackButDragsAndReopeningAreSafe() async throws {
        _ = NSApplication.shared
        let model = ConsoleModel(promo: true)
        let panel = ConsolePanel(model: model)
        let root = URL(filePath: "/tmp/\(UUID())")
        let files = (0..<3).map { root.appending(path: "\($0).png") }
        model.addToShelf(files)
        model.stackShelf([files[0]], on: files[1])
        model.showPanelNow()
        let stack = try #require(model.shelf.items.compactMap(\.stackID).first)
        model.showStack(stack)
        model.selectAllShelf()
        let press = CGPoint(x: 55, y: 75)
        panel.trackOutsideClick(.leftMouseUp, at: press) // окончание drag наружу
        panel.trackOutsideClick(.leftMouseDown, at: press)
        #expect(model.expanded)
        panel.trackOutsideClick(.leftMouseDragged, at: .zero)
        panel.trackOutsideClick(.leftMouseUp, at: press)
        #expect(model.expanded && model.activeStack == stack)
        panel.trackOutsideClick(.leftMouseDown, at: press)
        panel.trackOutsideClick(.leftMouseUp, at: press)
        #expect(!model.expanded && model.closingShelf)
        #expect(model.activeStack == stack && model.shelfOrder.count == 2)
        // В общем прогоне другие окна могут занять MainActor до запуска задачи закрытия.
        for _ in 0..<120 {
            if !model.closingShelf { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(!model.presentsShelf && !model.showsOverFullScreen)
        #expect(model.activeStack == nil && model.shelfSelection.isEmpty)
        model.showPanelNow()
        panel.trackOutsideClick(.rightMouseDown, at: press)
        #expect(model.closingShelf)
        model.toggle()
        try await Task.sleep(for: .milliseconds(600))
        #expect(model.expanded && model.contentShown && !model.closingShelf)
        #expect(model.shelf.items.count == 3)
    }

    @Test func revealHasIntermediateFramesAndEndsOnRight() async throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        let model = ConsoleModel(promo: true)
        let root = URL(filePath: "/tmp/\(UUID())")
        model.addToShelf((0..<10).map { root.appending(path:"\($0).pdf") })
        let panel = ConsolePanel(model: model)
        defer {
            model.setExpanded(false)
            panel.expandedChanged(overFullScreen: false)
            panel.orderOut(nil)
        }
        model.toggle()
        panel.place(on: screen, anchor: .bottomRight)
        panel.expandedChanged(overFullScreen: false)
        #expect(!panel.hasShadow)
        let newest = try #require(model.shelfOrder.first)
        var samples: [CGFloat] = []
        for _ in 0..<48 {
            try await Task.sleep(for: .milliseconds(20))
            if let rect = model.shelfFrames[newest] { samples.append(rect.midY) }
        }
        let end = try #require(samples.last)
        #expect(abs(end - model.fanLayout.centers[0].y * model.fanScale) < 1)
        #expect(abs(panel.frame.maxX - screen.visibleFrame.maxX + ConsoleLayout.screenGap) <= 1)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            #expect(samples.contains { $0 > end + 24 && $0 < model.fanLayout.origin.y * model.fanScale - 24 })
        }
        let size = panel.frame.size
        let gap = NSPoint(x: size.width - 80 * model.fanScale, y: 126 * model.fanScale)
        func send(_ type: NSEvent.EventType, _ point: NSPoint) throws {
            let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            panel.sendEvent(event)
        }
        let tile = NSPoint(x: size.width - 66 * model.fanScale, y: 350 * model.fanScale)
        try send(.leftMouseDown, gap)
        try send(.leftMouseDragged, tile)
        try send(.leftMouseUp, tile)
        try await Task.sleep(for: .milliseconds(60))
        #expect(model.expanded && !model.shelfSelection.isEmpty)
        try send(.leftMouseDown, gap)
        try send(.leftMouseUp, gap)
        try #require(model.closingShelf)
        panel.place(on: screen, anchor: .bottomRight)
        panel.expandedChanged(overFullScreen: false)
        #expect(panel.ignoresMouseEvents && panel.frame.size == size)
        #expect(model.showsOverFullScreen)
        var returning: [CGFloat] = []
        for _ in 0..<34 {
            try await Task.sleep(for: .milliseconds(20))
            if let rect = model.shelfFrames[newest] { returning.append(rect.midY) }
        }
        #expect(!model.presentsShelf && !model.showsOverFullScreen)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            #expect(returning.contains { $0 > end + 24 && $0 < model.fanLayout.origin.y * model.fanScale - 24 })
        }
    }
}
