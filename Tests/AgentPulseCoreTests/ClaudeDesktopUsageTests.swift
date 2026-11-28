import Foundation
import Testing
@testable import AgentPulseCore

@Suite struct ClaudeDesktopUsageTests {
    let account = "11111111-1111-4111-8111-111111111111"
    let org = "22222222-2222-4222-8222-222222222222"
    let other = "33333333-3333-4333-8333-333333333333"
    // Синтетический Chromium v10 fixture, зашифрованный openssl AES-128-CBC.
    let encrypted = Data(base64Encoded: "djEwvr3nbr+uvnup4QIlnqT5GRDvjDg8tUzGZ5qbTdxFgRWb2gcubQXp6MDFuLzmjYyk5aWKc5nfYpUKqug+HNG9OWTVAMU4p8o+yLVJr2WXFCBCsYrrTOfx9LZLK7B149N8112a4ejq9qRioDAEslXGOgzOBFcu0cnZ7s2XJkp+vom7K0ne7HFtNG8/YqHbr0Dnm/38X54gX2buWO3bRE1N0g==")!

    func data(_ value: Any) throws -> Data { try JSONSerialization.data(withJSONObject: value) }
    func key(account: String? = nil, org: String? = nil, code: Bool = false) -> String {
        (account.map { "acct:\($0)|" } ?? "") + "client:\(org ?? self.org):https://api.anthropic.com:user:profile user:inference" + (code ? " user:sessions:claude_code" : "")
    }
    func entry(_ token: String, expiry: Any = 4_102_444_800.0) -> [String: Any] { ["token": token, "expiresAt": expiry] }

    @Test func decryptsChromiumAndReadsActualNumericExpiry() throws {
        let plain = try ClaudeDesktopUsage.decrypt(encrypted, password: Data("synthetic-password".utf8))
        let value = try ClaudeDesktopUsage.credential(from: plain, account: account, now: Date())
        #expect(value.token == "synthetic-access")
        #expect(value.organization == org)
        #expect(throws: ClaudeDesktopUsage.Failure.self) {
            let invalid = try ClaudeDesktopUsage.decrypt(encrypted, password: Data("wrong-password".utf8))
            _ = try ClaudeDesktopUsage.credential(from: invalid, account: account, now: Date())
        }
    }

    @Test func boundAccountTakesPrecedenceAndOtherAccountsAreExcluded() throws {
        let cache = try data([key(): entry("unbound"), key(account: account): entry("current"), key(account: other): entry("other")])
        #expect(try ClaudeDesktopUsage.credential(from: cache, account: account, now: Date()).token == "current")
        let expired = try data([key(account: account): entry("expired", expiry: 1000)])
        #expect(throws: ClaudeDesktopUsage.Failure.expired) {
            try ClaudeDesktopUsage.credential(from: expired, account: account, now: Date())
        }
    }

    @Test func supportsMillisecondsAndISOExpiryAndPrefersDesktopScope() throws {
        let cache = try data([key(account: account): entry("desktop", expiry: 4_102_444_800_000.0), key(account: account, code: true): entry("code")])
        #expect(try ClaudeDesktopUsage.credential(from: cache, account: account, now: Date()).token == "desktop")
        let iso = try data([key(): entry("iso", expiry: "2100-01-01T00:00:00Z")])
        #expect(try ClaudeDesktopUsage.credential(from: iso, account: account, now: Date()).token == "iso")
    }

    @Test func ambiguousOrganizationsAreNeverGuessed() throws {
        let cache = try data([key(account: account): entry("first"), key(account: account, org: other): entry("second")])
        #expect(throws: ClaudeDesktopUsage.Failure.ambiguous) {
            try ClaudeDesktopUsage.credential(from: cache, account: account, now: Date())
        }
    }

    @Test func identityFingerprintChangesOnlyWithLoginDataAndSignOutIsNotALogin() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "config.json")
        func write(_ id: String, extra: Int = 0, credentials: Bool = true) throws {
            var config: [String: Any] = ["lastKnownAccountUuid": id, "windowSize": extra]
            if credentials { config["oauth:tokenCacheV2"] = encrypted.base64EncodedString() }
            try data(config).write(to: file)
        }
        try write(account)
        let initial = try ClaudeDesktopUsage.login(at: directory).fingerprint
        try write(account, extra: 42)
        #expect(try ClaudeDesktopUsage.login(at: directory).fingerprint == initial)
        try write(other)
        #expect(try ClaudeDesktopUsage.login(at: directory).fingerprint != initial)
        try write(account, credentials: false)
        #expect(throws: ClaudeDesktopUsage.Failure.signedOut) { try ClaudeDesktopUsage.login(at: directory) }
    }

    @Test func profileMismatchStopsBeforeUsageRequest() async {
        let login = ClaudeDesktopUsage.Login(account: account, encrypted: encrypted, fingerprint: "synthetic")
        let wrongProfile = try! data(["account": ["uuid": other], "organization": ["uuid": org]])
        let result = await ClaudeDesktopUsage.fetch(login: login, passwordLoader: { Data("synthetic-password".utf8) }) { request in
            #expect(request.url?.path == "/api/oauth/profile")
            return (wrongProfile, 200)
        }
        guard case .failure(.identity) = result else { Issue.record("Чужой аккаунт должен быть отвергнут"); return }
    }

    @Test func verifiedDesktopUsageHasOwnOriginAndNoInventedReset() async throws {
        let login = ClaudeDesktopUsage.Login(account: account, encrypted: encrypted, fingerprint: "synthetic")
        let profile = try data(["account": ["uuid": account], "organization": ["uuid": org]])
        let usage = try data(["five_hour": ["utilization": 7], "seven_day": ["utilization": 12, "resets_at": "2026-12-01T00:00:00Z"]])
        let result = await ClaudeDesktopUsage.fetch(login: login, passwordLoader: { Data("synthetic-password".utf8) }) { request in
            #expect(request.url?.host == "api.anthropic.com")
            #expect(request.httpMethod == "GET")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-access")
            return (request.url?.path == "/api/oauth/profile" ? profile : usage, 200)
        }
        guard case .success(let snapshot) = result else { Issue.record("Ожидались лимиты"); return }
        #expect(snapshot.origin == .claudeDesktop)
        #expect(snapshot.windows.map(\.usedPercent) == [7, 12])
        #expect(snapshot.windows.first?.resetsAt == nil)
        #expect(snapshot.windows.last?.resetsAt != nil)
        var book = LimitsBook()
        _ = book.ingest(snapshot, now: Date())
        #expect(LimitExplanation.text(service: .claude, kind: .week, book: book, now: Date()).contains("Источник: Приложение Claude"))
    }

    @Test(arguments: [401, 403, 429, 302, 500]) func HTTPFailuresNeverYieldFreshSnapshot(_ status: Int) async {
        let login = ClaudeDesktopUsage.Login(account: account, encrypted: encrypted, fingerprint: "synthetic")
        let result = await ClaudeDesktopUsage.fetch(login: login, passwordLoader: { Data("synthetic-password".utf8) }) { _ in (Data(), status) }
        guard case .failure = result else { Issue.record("HTTP \(status) не должен обновлять лимиты"); return }
    }
}
