import AgentPulseCore
import AppKit
import SwiftUI
import Testing
@testable import AgentPulse

/// Настоящие клики по плиткам: жест пустого места не должен сбрасывать выделение до клика по файлу.
@Suite @MainActor struct ShelfTileClickTests {
    private func click(_ window: NSWindow, at point: NSPoint, flags: NSEvent.ModifierFlags) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            window.sendEvent(event)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    }

    @Test func shiftAndCommandClicksExtendSelection() {
        _ = NSApplication.shared
        let model = ConsoleModel(promo: true)
        model.addToShelf(["a.txt", "b.txt", "c.txt", "d.txt", "e.txt"].map { URL(fileURLWithPath: "/tmp/pulse-example/" + $0) })
        let height = 242.0
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: ShelfTab(model: model).frame(width: 640, height: height))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let order = model.shelfOrder
        let frames = model.shelfFrames
        // Центр превью плитки в координатах окна (у окна ось Y снизу вверх).
        func point(_ index: Int) -> NSPoint {
            let frame = frames[order[index]]!
            return NSPoint(x: frame.midX + 8, y: height - (frame.minY + 38))
        }
        click(window, at: point(0), flags: [])
        #expect(model.shelfSelection.urls == [order[0]])
        click(window, at: point(2), flags: .shift)
        #expect(model.shelfSelection.urls == Set(order[0...2]))
        click(window, at: point(4), flags: .command)
        #expect(model.shelfSelection.urls == Set(order[0...2]).union([order[4]]))
        // Пустое место под плитками по-прежнему снимает выделение.
        click(window, at: NSPoint(x: frames[order[6 < order.count ? 6 : order.count - 1]]!.maxX + 60, y: height - (frames[order[0]]!.maxY + 20)), flags: [])
        #expect(model.shelfSelection.isEmpty)
    }

    /// «×» стоит только на плитке под курсором: выход с прежней, пришедший поздно или не пришедший, его не держит.
    @Test func removeButtonFollowsOnlyHoveredTile() {
        _ = NSApplication.shared
        let model = ConsoleModel(promo: true)
        model.addToShelf(["a.txt", "b.txt", "c.txt", "d.txt", "e.txt"].map { URL(fileURLWithPath: "/tmp/pulse-example/" + $0) })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 242), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: ShelfTab(model: model).frame(width: 640, height: 242))
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))

        func hoverViews(_ view: NSView) -> [NSView] {
            (String(describing: type(of: view)) == "ShelfHoverView" ? [view] : []) + view.subviews.flatMap(hoverViews)
        }
        let views = hoverViews(window.contentView!).sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
        #expect(views.count == 5)
        func send(_ type: NSEvent.EventType, _ index: Int) {
            #expect(views[index].trackingAreas.count == 1)
            let event = NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                               context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)!
            if type == .mouseEntered { views[index].mouseEntered(with: event) } else { views[index].mouseExited(with: event) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let order = model.shelfOrder
        send(.mouseEntered, 0)
        #expect(model.shelfHovered == order[0])
        // Курсор перешёл на вторую, выход с первой пришёл позже — «×» остаётся на второй.
        send(.mouseEntered, 1)
        send(.mouseExited, 0)
        #expect(model.shelfHovered == order[1])
        // Выход со второй не пришёл вовсе — новая плитка всё равно забирает «×».
        send(.mouseEntered, 4)
        #expect(model.shelfHovered == order[4])
        send(.mouseExited, 4)
        #expect(model.shelfHovered == nil)
    }
}
