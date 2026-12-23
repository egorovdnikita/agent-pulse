import Foundation

/// Бейдж показывает остаток, пороги предупреждений считаются по расходу.
public struct LimitsModule: ConsoleModule {
    public let id = ConsoleModuleID.limits
    public let title = "Нейросети"
    public let accent: UInt32 = 0x34C759
    public var book = LimitsBook()
    public init(book: LimitsBook = LimitsBook()) {
        if let snapshot = book.snapshots[.codex] {
            _ = ingest(snapshot, now: Date())
        }
    }

    public mutating func ingest(_ snapshot: LimitSnapshot, now: Date) -> [ToolSignal] {
        guard snapshot.service == .codex,
              let week = snapshot.windows.first(where: { $0.kind == .week }) else { return [] }
        return book.ingest(LimitSnapshot(service: .codex, windows: [week], at: snapshot.at), now: now)
    }

    public func priority(now: Date) -> ConsolePriority? {
        book.isCritical(.codex, now: now) ? .limitCritical : .limitsNormal
    }

    public func capsule(now: Date) -> CapsuleContent {
        let week = book.reading(.codex, .week, now: now)
        let ring = CapsuleRing(service: .codex, fraction: week.map { Double($0.remainingPercent) / 100 },
                               zone: week?.zone ?? .normal, stale: week?.stale ?? false)
        return CapsuleContent(rings: [ring], label: week.map { LimitText.label($0, now: now) } ?? LimitText.noData, labelService: .codex)
    }

    public mutating func tick(now: Date) -> [ToolSignal] {
        book.tick(now: now)
    }
}
