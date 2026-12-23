import Foundation
import CryptoKit

/// Один запрос за раз. Смена профиля отменяет право старого ответа менять Пульт,
/// а последнее выбранное значение ждёт освобождения транспорта.
public struct CodexLimitsRefresh: Sendable {
    public struct Profile: Codable, Equatable, Sendable {
        public let executable: String?
        public let home: String?
        public func cacheURL(in directory: URL = PulsePaths.supportDirectory) -> URL {
            let key = (executable ?? "") + "\0" + (home ?? "")
            let id = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
            return directory.appending(path: "limits-\(id).json")
        }
        public init(executable: String?, home: String?) {
            self.executable = executable?.isEmpty == false ? executable : nil
            self.home = home?.isEmpty == false ? home : nil
        }
    }
    public struct Request: Equatable, Sendable {
        public let profile: Profile
        fileprivate let generation: UInt64
        fileprivate let sequence: UInt64
    }
    public private(set) var profile: Profile?
    public private(set) var inFlight: Request?
    public private(set) var pending = false
    public private(set) var lastAttempt = Date.distantPast
    private var generation: UInt64 = 0
    private var sequence: UInt64 = 0
    public init() {}

    /// true — переключить состояние и кеш на выбранный профиль.
    @discardableResult
    public mutating func select(_ selected: Profile) -> Bool {
        guard selected != profile else { return false }
        profile = selected
        generation &+= 1
        pending = true
        return true
    }

    public mutating func begin(force: Bool, now: Date) -> Request? {
        if force { pending = true }
        guard inFlight == nil, let profile,
              pending || now.timeIntervalSince(lastAttempt) >= 60 else { return nil }
        pending = false
        sequence &+= 1
        let request = Request(profile: profile, generation: generation, sequence: sequence)
        inFlight = request
        lastAttempt = now
        return request
    }

    /// Только текущий запрос освобождает транспорт; только выбранный профиль может дать снимок.
    public mutating func finish(_ request: Request) -> Bool {
        guard inFlight == request else { return false }
        inFlight = nil
        return request.generation == generation && request.profile == profile
    }
}
