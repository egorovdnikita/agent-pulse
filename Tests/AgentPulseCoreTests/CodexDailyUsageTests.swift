import Foundation
import Testing
@testable import AgentPulseCore

@Suite struct CodexDailyUsageTests {
    let profile = CodexLimitsRefresh.Profile(executable: nil, home: "test")
    let start = Date(timeIntervalSince1970: 86400 * 20_000)
    var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func sample(_ used: Double, hour: Double, resetHour: Double = 48) -> LimitSnapshot {
        .init(service: .codex, windows: [.init(kind: .week, usedPercent: used,
              resetsAt: start.addingTimeInterval(resetHour * 3600))], at: start.addingTimeInterval(hour * 3600))
    }

    @Test func daysDistinguishMissingZeroAndObservedUsageAcrossReset() {
        var history = CodexDailyUsage(profile: profile)
        for snapshot in [sample(60, hour: 8), sample(63, hour: 15), sample(90, hour: 14),
                         sample(72, hour: 30), sample(72, hour: 31), sample(4, hour: 55, resetHour: 216)] {
            history.record(snapshot, calendar: utc)
        }
        let days = history.days(ending: start.addingTimeInterval(55 * 3600), calendar: utc)
        #expect(days.map(\.used) == [nil, nil, nil, nil, 3, 0, 4])
    }

    @Test func restartKeepsBaselineOnlyForMatchingProfile() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var history = CodexDailyUsage(profile: profile)
        history.record(sample(25, hour: 1), calendar: utc)
        history.save(to: url)
        let now = start.addingTimeInterval(7200)
        var restored = CodexDailyUsage.load(profile: profile, from: url, now: now)
        restored.record(sample(28, hour: 2), calendar: utc)
        #expect(restored.days(ending: now, calendar: utc).last?.used == 3)
        var other = CodexDailyUsage.load(profile: .init(executable: nil, home: "other"), from: url, now: now)
        other.record(sample(28, hour: 2), calendar: utc)
        other.save(to: url)
        let original = CodexDailyUsage.load(profile: profile, from: url, now: now)
        var resumed = original
        resumed.record(sample(29, hour: 3), calendar: utc)
        #expect(resumed.days(ending: now, calendar: utc).last?.used == 4)
        #expect(other.days(ending: now, calendar: utc).compactMap(\.used).isEmpty)
    }
}
