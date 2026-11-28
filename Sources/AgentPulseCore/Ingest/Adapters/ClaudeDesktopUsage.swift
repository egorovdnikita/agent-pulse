import Foundation
import CryptoKit
import CommonCrypto
import Security
import LocalAuthentication

/// Только авторизация приложения Claude и два GET-запроса: проверка входа и лимиты.
/// Содержимое чатов не читается. Вход CLI, файлы Claude и Keychain не изменяются.
public enum ClaudeDesktopUsage {
    public static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/Claude")
    }

    public struct Login: Sendable {
        let account: String
        let encrypted: Data
        public let fingerprint: String
    }

    public enum Failure: Error, Sendable {
        case signedOut, format, keychain, expired, ambiguous, identity, network, unauthorized, rateLimited
        public var message: String {
            switch self {
            case .signedOut: "Войди в приложении Claude"
            case .format: "Формат входа Claude изменился — обнови Pulse"
            case .keychain: "Разреши Pulse доступ к «Claude Safe Storage» и нажми «Обновить»"
            case .expired: "Открой приложение Claude, чтобы оно обновило вход"
            case .ambiguous: "Не удалось однозначно определить подписку приложения Claude"
            case .identity: "Аккаунт Claude меняется — ожидаю новый вход"
            case .network: "Не удалось получить лимиты приложения Claude — проверь сеть"
            case .unauthorized: "Проверь вход в приложении Claude"
            case .rateLimited: "Claude просит подождать перед обновлением лимитов"
            }
        }
    }

    public static func isPresent(at directory: URL = directory) -> Bool {
        FileManager.default.fileExists(atPath: directory.appending(path: "config.json").path)
    }

    public static func login(at directory: URL = directory) throws -> Login {
        struct Config: Decodable {
            let account: String?
            let current: String?
            let legacy: String?
            enum CodingKeys: String, CodingKey {
                case account = "lastKnownAccountUuid", current = "oauth:tokenCacheV2", legacy = "oauth:tokenCache"
            }
        }
        guard let data = try? Data(contentsOf: directory.appending(path: "config.json")),
              let config = try? JSONDecoder().decode(Config.self, from: data) else { throw Failure.format }
        guard let account = config.account, UUID(uuidString: account) != nil,
              let encoded = config.current ?? config.legacy, !encoded.isEmpty else { throw Failure.signedOut }
        guard let encrypted = Data(base64Encoded: encoded), encrypted.starts(with: Data("v10".utf8)) else { throw Failure.format }
        let fingerprint = SHA256.hash(data: Data(account.lowercased().utf8) + encrypted)
            .map { String(format: "%02x", $0) }.joined()
        return Login(account: account.lowercased(), encrypted: encrypted, fingerprint: fingerprint)
    }

    struct Credential: Sendable {
        let token: String
        let organization: String
    }

    /// Все подходящие записи должны однозначно указывать на одну подписку.
    static func credential(from data: Data, account: String, now: Date) throws -> Credential {
        struct Entry: Decodable {
            let token: String?
            let expiresAt: Date?
            enum CodingKeys: String, CodingKey { case token, expiresAt }
            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                token = try? container.decode(String.self, forKey: .token)
                if let number = try? container.decode(Double.self, forKey: .expiresAt), number.isFinite {
                    expiresAt = Date(timeIntervalSince1970: number > 100_000_000_000 ? number / 1000 : number)
                } else if let text = try? container.decode(String.self, forKey: .expiresAt) {
                    let fractional = ISO8601DateFormatter()
                    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                    expiresAt = fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
                } else { expiresAt = nil }
            }
        }
        guard let cache = try? JSONDecoder().decode([String: Entry].self, from: data) else { throw Failure.format }
        var candidates: [(credential: Credential, bound: Bool, code: Bool)] = []
        for (key, entry) in cache {
            var key = key
            let bound = key.hasPrefix("acct:")
            if bound {
                let pieces = key.dropFirst(5).split(separator: "|", maxSplits: 1)
                guard pieces.count == 2, pieces[0].lowercased() == account.lowercased() else { continue }
                key = String(pieces[1])
            }
            let pieces = key.components(separatedBy: ":https://api.anthropic.com:")
            guard pieces.count == 2 else { continue }
            let identity = pieces[0].split(separator: ":")
            let scopes = Set(pieces[1].split(separator: " ").map(String.init))
            guard identity.count == 2, let org = UUID(uuidString: String(identity[1])),
                  scopes.isSuperset(of: ["user:profile", "user:inference"]), let token = entry.token, !token.isEmpty,
                  let expiry = entry.expiresAt,
                  expiry > now.addingTimeInterval(30) else { continue }
            candidates.append((Credential(token: token, organization: org.uuidString.lowercased()), bound, scopes.contains("user:sessions:claude_code")))
        }
        let owned = candidates.contains { $0.bound } ? candidates.filter { $0.bound } : candidates
        guard !owned.isEmpty else { throw Failure.expired }
        guard Set(owned.map { $0.credential.organization }).count == 1 else { throw Failure.ambiguous }
        let preferred = owned.contains { !$0.code } ? owned.filter { !$0.code } : owned
        guard Set(preferred.map { $0.credential.token }).count == 1,
              let credential = preferred.first?.credential else { throw Failure.ambiguous }
        return credential
    }

    static func decrypt(_ encrypted: Data, password: Data) throws -> Data {
        guard encrypted.starts(with: Data("v10".utf8)) else { throw Failure.format }
        let salt = Array("saltysalt".utf8)
        var key = [UInt8](repeating: 0, count: 16)
        defer { _ = key.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) } }
        let derived = password.withUnsafeBytes { secret in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), secret.bindMemory(to: Int8.self).baseAddress,
                                password.count, salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003, &key, key.count)
        }
        guard derived == kCCSuccess else { throw Failure.format }
        let input = Data(encrypted.dropFirst(3)), iv = [UInt8](repeating: 32, count: 16)
        var output = [UInt8](repeating: 0, count: input.count + 16), written = 0
        let capacity = output.count
        let result = input.withUnsafeBytes { bytes in
            CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                    key, key.count, iv, bytes.baseAddress, input.count, &output, capacity, &written)
        }
        guard result == kCCSuccess else { throw Failure.format }
        defer { _ = output.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) } }
        return Data(output.prefix(written))
    }

    private static func password(allowPrompt: Bool) throws -> Data {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Claude Safe Storage", kSecAttrAccount as String: "Claude Key",
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        if !allowPrompt {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = context
        }
        var value: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess,
              let password = value as? Data else { throw Failure.keychain }
        return password
    }

    static func validatesProfile(_ data: Data, account: String, organization: String) -> Bool {
        struct Profile: Decodable {
            struct Identity: Decodable { let uuid: String }
            let account: Identity
            let organization: Identity
        }
        guard let profile = try? JSONDecoder().decode(Profile.self, from: data) else { return false }
        return profile.account.uuid.lowercased() == account.lowercased()
            && profile.organization.uuid.lowercased() == organization.lowercased()
    }

    public static func parse(_ data: Data, now: Date = Date()) -> LimitSnapshot? {
        guard let limits = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let wrapped = try? JSONSerialization.data(withJSONObject: ["type": "control_response", "response": [
                "subtype": "success", "request_id": "pulse-usage", "response": ["rate_limits_available": true, "rate_limits": limits]]]),
              var snapshot = ClaudeUsage.parse(wrapped, now: now) else { return nil }
        snapshot.origin = .claudeDesktop
        return snapshot
    }

    // Не следуем редиректам с авторизацией. Cookies/URLCache на диск не пишутся.
    private final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    public static func fetch(login: Login, allowPrompt: Bool) async -> Result<LimitSnapshot, Failure> {
        return await fetch(login: login, passwordLoader: { try password(allowPrompt: allowPrompt) })
    }

    typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)

    static func fetch(login: Login, passwordLoader: @escaping @Sendable () throws -> Data,
                      transport: Transport? = nil) async -> Result<LimitSnapshot, Failure> {
        do {
            let credential: Credential = try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    do {
                        var password = try passwordLoader()
                        defer { password.resetBytes(in: 0..<password.count) }
                        var plain = try decrypt(login.encrypted, password: password)
                        defer { plain.resetBytes(in: 0..<plain.count) }
                        continuation.resume(returning: try Self.credential(from: plain, account: login.account, now: Date()))
                    } catch { continuation.resume(throwing: error) }
                }
            }
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.urlCache = nil
            config.timeoutIntervalForRequest = 20
            config.timeoutIntervalForResource = 25
            let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            func get(_ path: String) async throws -> Data {
                var request = URLRequest(url: URL(string: "https://api.anthropic.com/api/oauth/" + path)!)
                request.setValue("Bearer " + credential.token, forHTTPHeaderField: "Authorization")
                request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
                let version = ClaudeUsage.locate().map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().lastPathComponent }
                request.setValue(version.map { "claude-code/" + $0 } ?? "AgentPulse", forHTTPHeaderField: "User-Agent")
                let data: Data, status: Int
                if let transport { (data, status) = try await transport(request) }
                else {
                    let response: URLResponse
                    (data, response) = try await session.data(for: request)
                    guard let http = response as? HTTPURLResponse else { throw Failure.network }
                    status = http.statusCode
                }
                if status == 429 { throw Failure.rateLimited }
                if status == 401 || status == 403 { throw Failure.unauthorized }
                guard status == 200, data.count <= 1_048_576 else { throw Failure.network }
                return data
            }
            let profile = try await get("profile")
            guard validatesProfile(profile, account: login.account, organization: credential.organization) else { throw Failure.identity }
            let data = try await get("usage?skip_spend=1")
            guard let snapshot = parse(data) else { throw Failure.format }
            return .success(snapshot)
        } catch let failure as Failure { return .failure(failure) }
        catch { return .failure(.network) }
    }
}
