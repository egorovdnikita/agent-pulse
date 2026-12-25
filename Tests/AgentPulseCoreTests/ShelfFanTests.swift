import Foundation
import Testing
@testable import AgentPulseCore

@Suite struct ShelfFanTests {
    @Test func twoRingsFollowApprovedCentersWithoutOverlap() throws {
        let points = ShelfFan.layout(for: 10).centers
        try #require(points.count == 10)
        #expect(points[0] == CGPoint(x: 574, y: 75))
        #expect(points[6] == CGPoint(x: 574, y: 256))
        for ring in [points[0..<6], points[6..<10]] {
            for (a, b) in zip(ring, ring.dropFirst()) { #expect(a.x > b.x && a.y < b.y) }
        }
        let bounds = CGRect(x: 0, y: 0, width: ConsoleLayout.expandedWidth, height: ShelfFan.height)
        var previous: [CGRect] = []
        for point in points {
            let tile = CGRect(origin: CGPoint(x: point.x - ShelfFan.tile.width / 2, y: point.y - ShelfFan.tile.height / 2), size: ShelfFan.tile)
            #expect(bounds.contains(tile))
            #expect(!previous.contains(where: { $0.intersects(tile) }))
            previous.append(tile)
        }
    }

    @Test func growsToSixAndThenAddsOnlyTheInnerRing() throws {
        let full = ShelfFan.layout(for: 10)
        var previous = CGSize.zero
        for count in 1...10 {
            let layout = ShelfFan.layout(for: count)
            try #require(layout.centers.count == count)
            if count <= 6 {
                #expect(layout.size.width > previous.width)
                #expect(layout.size.height > previous.height)
            } else {
                #expect(layout.size == full.size)
                #expect(layout.centers == Array(full.centers.prefix(count)))
            }
            previous = layout.size
            let bounds = CGRect(origin: .zero, size: layout.size)
            var frames = [CGRect]()
            for p in layout.centers {
                let tile = CGRect(x: p.x - 60, y: p.y - 52, width: 120, height: 104)
                #expect(bounds.contains(tile))
                #expect(!frames.contains { $0.intersects(tile) })
                frames.append(tile)
            }
            #expect(layout.centers.first?.y == 75)
        }
        let single = ShelfFan.layout(for: 1)
        #expect(single.size.height - single.centers[0].y == 56)
        #expect(single.dockGap == 16)
    }

    @Test func dockClearanceAndSmallDisplays() {
        for width in [800.0, 1280, 1920] {
            for size in [32.0, 80, 128] {
                for hidden in [false, true] {
                    let screen = CGRect(x: -width, y: -80, width: width, height: width * 0.625)
                    let inset = hidden ? 0.0 : size + 24
                    let visible = CGRect(x: screen.minX, y: screen.minY + inset, width: width, height: screen.height - inset - 28)
                    let dock = DockMetrics(edge: .bottom, tileSize: size, icons: 22, hidden: hidden)
                    for count in 0...10 {
                        let layout = ShelfFan.layout(for: count)
                        let y = ShelfFan.bottom(screen: screen, visible: visible, dock: dock, count: count)
                        let scale = ShelfFan.scale(visible: visible, bottom: y, count: count)
                        #expect(y >= screen.minY + size + 24 + layout.dockGap)
                        #expect(scale > 0 && scale <= 1)
                        #expect(y + scale * layout.size.height <= visible.maxY)
                        #expect(scale * layout.size.width <= visible.width)
                        if width == 1920 { #expect(scale == 1) }
                    }
                }
            }
        }
    }

    @Test func mascotMovesAboveWideDockWithoutChangingScale() {
        let screen = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let visible = CGRect(x: 0, y: 110, width: 1920, height: 940)
        for icons in [10, 22] {
            let dock = DockMetrics(edge: .bottom, tileSize: 80, icons: icons, hidden: false)
            let lift = ShelfFan.mascotLift(screen: screen, visible: visible, dock: dock, diameter: 52)
            #expect(lift == (icons == 22 ? 110 : 0))
        }
    }

    @Test func columnsShareOverflowAndKeepIndependentHistory() {
        for column in [ShelfFan.Column.outer, .inner] {
            var scroll = ShelfScroll(page: 0, count: 11)
            scroll.move(column, by: -1)
            #expect(scroll.visible == Array(0..<10))
            scroll.move(column, by: 1)
            let expected = column == .outer ? [1,2,3,4,5,10,6,7,8,9] : [0,1,2,3,4,5,7,8,9,10]
            #expect(scroll.visible == expected)
            scroll.move(column, by: 1)
            #expect(scroll.visible == expected)
            scroll.move(column, by: -1)
            #expect(scroll.visible == Array(0..<10))
        }
        var scroll = ShelfScroll(page: 0, count: 500)
        for i in 10..<500 {
            scroll.move(i.isMultiple(of: 2) ? .outer : .inner, by: 1)
            #expect(scroll.visible.contains(i))
            #expect(Set(scroll.visible).count == 10)
        }
        var last = ShelfScroll(page: 1, count: 11)
        last.move(.outer, by: -1)
        #expect(last.visible == [9])
    }

    @Test func longPreciseScrollKeepsMovingWithinColumn() {
        var wheel = ShelfWheel()
        func move(_ delta: Double) -> Int {
            wheel.step(delta: delta, inverted: false, precise: true, began: false, time: 1, continuous: true)
        }
        #expect(move(-12) == 1)
        #expect(move(-24) == 0)
        #expect(move(-24) == 1)
        #expect(move(12) == -1)
    }

    @Test func wheelTowardUserMovesToOlderPages() {
        var wheel = ShelfWheel()
        for inverted in [false, true] {
            let delta = inverted ? 1.0 : -1.0
            #expect(wheel.step(delta: delta, inverted: inverted, precise: false, began: false, time: 0) == 1)
            #expect(wheel.step(delta: -delta, inverted: inverted, precise: false, began: false, time: 1) == -1)
            #expect(wheel.step(delta: 7 * delta, inverted: inverted, precise: true, began: true, time: 2) == 0)
            #expect(wheel.step(delta: 7 * delta, inverted: inverted, precise: true, began: false, time: 2.1) == 1)
            #expect(wheel.step(delta: 18 * delta, inverted: inverted, precise: true, began: false, time: 2.2) == 0)
        }
    }
}
