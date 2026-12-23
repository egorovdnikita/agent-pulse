import Foundation

/// Центры в координатах макета 1:1, слева сверху. Порядок совпадает с выбором ⇧.
public enum ShelfFan {
    public static let height = 610.0
    public static let tile = CGSize(width: 120, height: 104)
    public static let clearance = 44.0
    public static let pageSize = 10

    /// Плитки сохраняют натуральный размер. Радиусы подобраны по зазорам между рамками.
    public struct Layout: Sendable {
        public let size: CGSize
        public let centers: [CGPoint]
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
        let inner = [90.0, 61, 28, 0].prefix(max(0, count - 6)).map { point(298, $0) }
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

/// Одна засечка колеса или один жест трекпада — одна десятка.
public struct ShelfWheel {
    private var distance = 0.0
    private var last: TimeInterval = -.infinity
    private var handled = false
    public init() {}

    public mutating func step(delta: Double, inverted: Bool, precise: Bool, began: Bool, time: TimeInterval) -> Int {
        let dy = inverted ? -delta : delta
        guard dy != 0 else { return 0 }
        if !precise { return dy < 0 ? 1 : -1 }
        if began || time - last > 0.25 || distance * dy < 0 {
            distance = 0
            handled = false
        }
        last = time
        distance += dy
        guard !handled, abs(distance) >= 12 else { return 0 }
        handled = true
        return distance < 0 ? 1 : -1
    }
}
