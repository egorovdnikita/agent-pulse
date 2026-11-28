import Foundation
import Testing
@testable import AgentPulseCore

@Suite struct ClaudeUsageTests {
    func response(_ windows: [String: Any], available: Bool = true, request: String = "pulse-usage") throws -> Data {
        try JSONSerialization.data(withJSONObject: ["type": "control_response", "response": ["subtype": "success", "request_id": request, "response": ["rate_limits_available": available, "rate_limits": windows]]])
    }
    @Test func parsesNativeCLIWithoutSessionCost() throws {
        let now = Date()
        let data = try response(["five_hour": ["utilization": 31, "resets_at": "2026-11-11T01:50:00.561010+00:00"], "seven_day": ["utilization": 27, "resets_at": "2026-11-16T02:00:00Z"]])
        let result = try #require(ClaudeUsage.parse(data, now: now))
        #expect(result.service == .claude)
        #expect(result.at == now)
        #expect(result.origin == .claudeUsage)
        #expect(result.windows.map(\.usedPercent) == [31, 27])
        #expect(result.windows.allSatisfy { $0.resetsAt != nil })
    }
    @Test func missingOrUnsupportedUsageNeverMarksCacheFresh() throws {
        #expect(ClaudeUsage.parse(try response([:])) == nil)
        #expect(ClaudeUsage.parse(try response(["five_hour": ["utilization": 10]], available: false)) == nil)
        #expect(ClaudeUsage.parse(try response(["five_hour": ["utilization": 10]], request: "pulse-init")) == nil)
        #expect(ClaudeUsage.parse(try response(["five_hour": ["utilization": true]])) == nil)
        #expect(ClaudeUsage.parse(Data("{}".utf8)) == nil)
    }
    @Test func refreshEveryMinuteWhenOpenAndFiveMinutesInBackground() {
        let now = Date(), last = Date().addingTimeInterval(-61)
        #expect(ClaudeUsage.shouldRefresh(lastAttempt: last, now: now, frequent: true, inFlight: false))
        #expect(!ClaudeUsage.shouldRefresh(lastAttempt: last, now: now, frequent: false, inFlight: false))
        #expect(!ClaudeUsage.shouldRefresh(lastAttempt: .distantPast, now: now, frequent: true, inFlight: true))
        #expect(!ClaudeUsage.shouldRefresh(lastAttempt: now, now: now, frequent: true, inFlight: false))
        #expect(ClaudeUsage.shouldRefresh(lastAttempt: now.addingTimeInterval(-300), now: now, frequent: false, inFlight: false))
    }
    @Test func onlyControlRequestsAndNoPromptsOrTools() throws {
        let commands = [ClaudeUsage.initialize, ClaudeUsage.readUsage]
        for command in commands {
            let json = try #require(JSONSerialization.jsonObject(with: Data(command.utf8)) as? [String: Any])
            #expect(json["type"] as? String == "control_request")
            #expect(json["message"] == nil)
        }
        #expect(ClaudeUsage.arguments.contains("--no-session-persistence"))
        #expect(ClaudeUsage.arguments.contains("--disable-slash-commands"))
        #expect(ClaudeUsage.arguments.contains("--strict-mcp-config"))
        #expect(ClaudeUsage.arguments.contains(#"{"disableAllHooks":true}"#))
    }
    @Test func accountChangeAndLogoutInvalidateIdentityButOtherSettingsDoNot() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        func write(_ id: String, organization: String = "org", extra: Int = 0) throws {
            let data = try JSONSerialization.data(withJSONObject: ["oauthAccount": ["accountUuid": id, "organizationUuid": organization], "numStartups": extra])
            try data.write(to: home.appending(path: ".claude.json"))
        }
        let loggedOut = ClaudeUsage.accountFingerprint(home: home)
        try write("account-a")
        let first = ClaudeUsage.accountFingerprint(home: home)
        #expect(first != loggedOut)
        #expect(!first.contains("account-a"))
        try write("account-a", extra: 2)
        #expect(ClaudeUsage.accountFingerprint(home: home) == first)
        try write("account-b")
        #expect(ClaudeUsage.accountFingerprint(home: home) != first)
        try write("account-a", organization: "other-org")
        #expect(ClaudeUsage.accountFingerprint(home: home) != first)
        try FileManager.default.removeItem(at: home.appending(path: ".claude.json"))
        #expect(ClaudeUsage.accountFingerprint(home: home) == loggedOut)
    }

    @Test func clearingAccountRemovesBothWindowsAndRestButPreservesOtherService() {
        var book = LimitsBook()
        let now = Date()
        _ = book.ingest(LimitSnapshot(service: .claude, windows: [.init(kind: .fiveHour, usedPercent: 100, resetsAt: nil), .init(kind: .week, usedPercent: 99, resetsAt: nil)], at: now), now: now)
        _ = book.ingest(LimitSnapshot(service: .codex, windows: [.init(kind: .fiveHour, usedPercent: 20, resetsAt: nil)], at: now), now: now)
        _ = book.markResting(.claude)
        book.clear(.claude)
        #expect(book.snapshots[.claude] == nil)
        #expect(!book.resting.contains(.claude))
        #expect(book.reading(.codex, .fiveHour, now: now)?.usedPercent == 20)
        _ = book.ingest(LimitSnapshot(service: .claude, windows: [.init(kind: .fiveHour, usedPercent: 0, resetsAt: nil)], at: now), now: now)
        #expect(book.reading(.claude, .week, now: now) == nil)
        #expect(book.reading(.claude, .fiveHour, now: now)?.zone == .normal)
    }
}
