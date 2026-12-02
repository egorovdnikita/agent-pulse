import Foundation
import Testing
@testable import AgentPulseCore

@Suite struct CodexLimitsRefreshTests {
    private func makeRequest(_ refresh: inout CodexLimitsRefresh, force: Bool = false, now: Date) throws -> CodexLimitsRefresh.Request {
        let result = refresh.begin(force: force, now: now)
        return try #require(result)
    }
    let a = CodexLimitsRefresh.Profile(executable: "codex", home: "synthetic-a")
    let b = CodexLimitsRefresh.Profile(executable: "codex", home: "synthetic-b")
    let c = CodexLimitsRefresh.Profile(executable: "codex", home: "synthetic-c")
    @Test func profileChangeRejectsOldAnswerAndStartsSelectedProfileImmediately() throws {
        var refresh = CodexLimitsRefresh(); let now = Date()
        let result1 = refresh.select(a)
        #expect(result1)
        let old = try makeRequest(&refresh, force: false, now: now)
        let result2 = refresh.select(b)
        #expect(result2)
        let result3 = refresh.begin(force: true, now: now) == nil
        #expect(result3)
        let result4 = !refresh.finish(old)
        #expect(result4)
        let selected = try makeRequest(&refresh, force: false, now: now)
        #expect(selected.profile == b)
        let result5 = refresh.finish(selected)
        #expect(result5)
    }
    @Test func quickSwitchesCoalesceAndReturningToAStillRejectsOldA() throws {
        var refresh = CodexLimitsRefresh(); let now = Date()
        refresh.select(a)
        let old = try makeRequest(&refresh, force: false, now: now)
        refresh.select(b); refresh.select(c); refresh.select(a)
        let result6 = !refresh.finish(old)
        #expect(result6)
        let latest = try makeRequest(&refresh, force: false, now: now)
        #expect(latest.profile == a)
        let result7 = refresh.finish(latest)
        #expect(result7)
        let result8 = !refresh.finish(old)
        #expect(result8)
    }
    @Test func normalIntervalManualRetryAndSameProfileDoNotResetSelection() throws {
        var refresh = CodexLimitsRefresh(); let now = Date()
        refresh.select(a)
        let request = try makeRequest(&refresh, force: false, now: now)
        let result9 = !refresh.select(a)
        #expect(result9)
        let result10 = refresh.finish(request)
        #expect(result10)
        let result11 = refresh.begin(force: false, now: now.addingTimeInterval(59)) == nil
        #expect(result11)
        let manual = try makeRequest(&refresh, force: true, now: now)
        let result12 = refresh.finish(manual)
        #expect(result12)
        let result13 = refresh.begin(force: false, now: now.addingTimeInterval(60)) != nil
        #expect(result13)
    }
    @Test func manualRefreshDuringRequestIsQueuedOnce() throws {
        var refresh = CodexLimitsRefresh(); let now = Date()
        refresh.select(a)
        let request = try makeRequest(&refresh, force: false, now: now)
        let result14 = refresh.begin(force: true, now: now) == nil
        #expect(result14)
        let result15 = refresh.begin(force: true, now: now) == nil
        #expect(result15)
        let result16 = refresh.finish(request)
        #expect(result16)
        let retry = try makeRequest(&refresh, force: false, now: now)
        #expect(!refresh.pending)
        let result17 = refresh.finish(retry)
        #expect(result17)
        let result18 = refresh.begin(force: false, now: now) == nil
        #expect(result18)
    }
    @Test func emptyAndDefaultProfilesAreOneSelectionButExecutableChangeIsNew() {
        var refresh = CodexLimitsRefresh()
        let result19 = refresh.select(.init(executable: nil, home: nil))
        #expect(result19)
        let result20 = !refresh.select(.init(executable: "", home: ""))
        #expect(result20)
        let result21 = refresh.select(.init(executable: "different-codex", home: nil))
        #expect(result21)
    }
}
