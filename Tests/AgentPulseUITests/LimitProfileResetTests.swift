import AgentPulseCore
import Foundation
import Testing
@testable import AgentPulse

@Suite @MainActor struct LimitProfileResetTests {
    @Test func selectingAnotherAccountRemovesBothCodexWindowsAndRestButKeepsClaude() {
        let model = ConsoleModel(promo: true)
        let now = Date()
        model.ingest(.init(service: .claude, windows: [.init(kind: .fiveHour, usedPercent: 32, resetsAt: nil)], at: now))
        model.ingest(.init(service: .codex, windows: [.init(kind: .fiveHour, usedPercent: 100, resetsAt: nil), .init(kind: .week, usedPercent: 98, resetsAt: nil)], at: now))
        model.markResting(.codex)
        model.clearLimits(.codex)
        #expect(model.limits.book.snapshots[.codex] == nil)
        #expect(!model.limits.book.resting.contains(.codex))
        #expect(model.limits.book.reading(.claude, .fiveHour, now: now)?.usedPercent == 32)
        // Новый аккаунт вернул только одно окно — старое недельное не должно примешаться.
        model.ingest(.init(service: .codex, windows: [.init(kind: .fiveHour, usedPercent: 5, resetsAt: nil)], at: now))
        #expect(model.limits.book.reading(.codex, .week, now: now) == nil)
        #expect(model.limits.book.reading(.codex, .fiveHour, now: now)?.zone == .normal)
    }
    @Test func failedSelectedProfileDoesNotRestorePreviousCachedNumbers() throws {
        let model = ConsoleModel(promo: true)
        var refresh = CodexLimitsRefresh()
        let now = Date()
        refresh.select(.init(executable: nil, home: "synthetic-a"))
        let initial = refresh.begin(force: false, now: now)
        let old = try #require(initial)
        model.ingest(.init(service: .codex, windows: [.init(kind: .week, usedPercent: 80, resetsAt: nil)], at: now))
        let changed = refresh.select(.init(executable: nil, home: "synthetic-b"))
        if changed { model.clearLimits(.codex) }
        let accepted = refresh.finish(old)
        #expect(!accepted)
        let next = refresh.begin(force: false, now: now)
        let selected = try #require(next)
        // Завершение с ошибкой: нет нового снимка для ingest.
        let finished = refresh.finish(selected)
        #expect(finished)
        #expect(model.limits.book.snapshots[.codex] == nil)
    }
}
