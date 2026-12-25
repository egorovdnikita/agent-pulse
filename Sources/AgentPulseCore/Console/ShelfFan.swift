import Foundation

/// Центры в координатах макета 1:1, слева сверху. Порядок совпадает с выбором ⇧.
public enum ShelfFan {
    public static let height = 610.0
    public static let tile = CGSize(width: 120, height: 104)
    public static let clearance = 44.0
    public static let pageSize = 10
    public static let outerSize = 6
    public enum Column: Sendable { case outer, inner }

    /// Плитки сохраняют натуральный размер. Радиусы подобраны по зазорам между рамками.
    public struct Layout: Sendable {
        public let size: CGSize
        public let centers: [CGPoint]
        public func column(at point: CGPoint) -> Column? {
            var closest: Column?
            var distance = CGFloat.infinity
            for (index, center) in centers.enumerated() {
                let dx = abs(center.x - point.x), dy = abs(center.y - point.y)
                guard dx <= tile.width / 2 + 16, dy <= tile.height / 2 + 16 else { continue }
                let d = dx * dx + dy * dy
                if d < distance {
                    distance = d
                    closest = index < outerSize ? .outer : .inner
                }
            }
            return closest
        }
        public var origin: CGPoint { CGPoint(x: size.width - 66, y: size.height - 8) }
        public var dockGap: CGFloat {
            switch centers.count {
            case 1: 16
            case 2: 24
            case 3: 32
            case 4: 38
            default: ShelfFan.clearance
            }
        }
    }

    private static let layouts: [Layout] = (0...pageSize).map { count in
        if count == 0 { return Layout(size: CGSize(width: 248, height: 66), centers: []) }
        if count == 1 { return Layout(size: CGSize(width: 144, height: 131), centers: [CGPoint(x: 78, y: 75)]) }
        if count == 2 {
            return Layout(size: CGSize(width: 298, height: 211),
                          centers: [CGPoint(x: 232, y: 75), CGPoint(x: 90, y: 155)])
        }
        let radius: CGFloat
        let angles: [Double]
        switch count {
        case 3: (radius, angles) = (204, [90, 45, 0])
        case 4: (radius, angles) = (316, [90, 61, 29, 0])
        case 5: (radius, angles) = (394, [90, 68, 45, 22, 0])
        default: (radius, angles) = (479, [90, 73.5, 55, 35, 16.5, 0])
        }
        let size = CGSize(width: ConsoleLayout.expandedWidth - 479 + radius, height: height - 479 + radius)
        func point(_ r: CGFloat, _ degrees: Double) -> CGPoint {
            let angle = degrees * .pi / 180
            return CGPoint(x: size.width - (66 + r * cos(angle)).rounded(),
                           y: (size.height - 56 - r * sin(angle)).rounded())
        }
        let outer = angles.map { point(radius, $0) }
        let inner = [90.0, 61, 28, 0].prefix(max(0, count - outerSize)).map { point(298, $0) }
        return Layout(size: size, centers: outer + inner)
    }

    public static func layout(for count: Int) -> Layout {
        layouts[min(pageSize, max(0, count))]
    }

    /// Когда Dock доходит до маскота, поднимаем весь ряд вместе с бейджем.
    public static func mascotLift(screen: CGRect, visible: CGRect, dock: DockMetrics?, diameter: Double) -> Double {
        guard let dock, dock.edge == .bottom else { return 0 }
        let side = (screen.width - dock.length) / 2
        guard side < diameter * 1.1 + 12 + 40 + ConsoleLayout.screenGap else { return 0 }
        return max(visible.minY - screen.minY, dock.hidden ? dock.tileSize + 32 : 0)
    }

    public static func scale(visible: CGRect, bottom: Double, count: Int = pageSize) -> CGFloat {
        let size = layout(for: count).size
        let width = visible.width - 2 * ConsoleLayout.screenGap
        let height = visible.maxY - bottom - ConsoleLayout.screenGap
        return max(0, min(1, width / size.width, height / size.height))
    }

    /// Фактическая полоса Dock, включая случай, когда у края уже нет места для капсулы.
    public static func bottom(screen: CGRect, visible: CGRect, dock: DockMetrics?, count: Int = pageSize) -> CGFloat {
        let autoHide = dock?.edge == .bottom && dock?.hidden == true
        let reserved = autoHide ? (dock?.tileSize ?? 0) + 32 : 0
        return max(visible.minY, screen.minY + reserved) + layout(for: count).dockGap
    }
}

/// У дуг своя история, а следующие карточки общие: даже 11-я доступна с обеих сторон.
public struct ShelfScroll: Equatable, Sendable {
    private var outer: [Int]
    private var inner: [Int]
    private var remaining: [Int]
    private let width: Int
    public var count: Int { outer.count + inner.count + remaining.count }

    public init(page: Int, count: Int) {
        let start = max(0, min(page * ShelfFan.pageSize, count))
        let end = min(start + ShelfFan.pageSize, count)
        width = end - start
        if width <= ShelfFan.outerSize {
            outer = Array(0..<end)
            inner = []
        } else {
            outer = (0..<end).filter { $0 % ShelfFan.pageSize < ShelfFan.outerSize }
            inner = (0..<end).filter { $0 % ShelfFan.pageSize >= ShelfFan.outerSize }
        }
        remaining = Array(end..<count)
    }

    public var visible: [Int] {
        Array(outer.suffix(min(width, ShelfFan.outerSize))) + inner.suffix(max(0, width - ShelfFan.outerSize))
    }

    public mutating func move(_ column: ShelfFan.Column, by step: Int) {
        let size = column == .outer ? min(width, ShelfFan.outerSize) : max(0, width - ShelfFan.outerSize)
        guard size > 0 else { return }
        var track = column == .outer ? outer : inner
        if step > 0, let index = remaining.firstIndex(where: { $0 > (track.last ?? -1) }) {
            track.append(remaining.remove(at: index))
        } else if step < 0, track.count > size {
            let index = track.removeLast()
            remaining.insert(index, at: remaining.firstIndex(where: { $0 > index }) ?? remaining.endIndex)
        }
        if column == .outer { outer = track } else { inner = track }
    }
}

/// Колесо листает по одному шагу. Длинный жест с ⇧ продолжает двигать карточки.
public struct ShelfWheel {
    private var distance = 0.0
    private var lastDelta = 0.0
    private var last: TimeInterval = -.infinity
    private var handled = false
    public init() {}

    public mutating func step(delta: Double, inverted: Bool, precise: Bool, began: Bool, time: TimeInterval,
                              continuous: Bool = false) -> Int {
        let dy = inverted ? -delta : delta
        guard dy != 0 else { return 0 }
        if !precise { return dy < 0 ? 1 : -1 }
        if began || time - last > 0.25 || lastDelta * dy < 0 {
            distance = 0
            handled = false
        }
        last = time
        lastDelta = dy
        distance += dy
        let threshold = handled ? 48.0 : 12.0
        guard (!handled || continuous), abs(distance) >= threshold else { return 0 }
        let direction = distance < 0 ? 1 : -1
        distance += Double(direction) * threshold
        handled = true
        return direction
    }
}
