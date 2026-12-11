import Foundation

/// Прирост недельного счётчика, который можно отнести к одному местному дню.
public struct CodexDailyUsage: Codable, Sendable {
    private struct Sample: Codable, Sendable {
        let at: Date
        let reset: Date
        let used: Double
    }

    private var profile: CodexLimitsRefresh.Profile
    private var last: Sample?
    private var totals: [Date: Double] = [:]

    public init(profile: CodexLimitsRefresh.Profile) { self.profile = profile }

    public mutating func record(_ snapshot: LimitSnapshot, calendar: Calendar = .current) {
        guard snapshot.service == .codex,
              let week = snapshot.windows.first(where: { $0.kind == .week }),
              let reset = week.resetsAt, (0...100).contains(week.usedPercent) else { return }
        let at = week.observedAt ?? snapshot.at
        guard reset > at, last.map({ $0.at < at }) ?? true else { return }
        let day = calendar.startOfDay(for: at)
        if let cutoff = calendar.date(byAdding: .day, value: -6, to: day) {
            totals = totals.filter { $0.key >= cutoff }
        }
        let previous = last
        last = Sample(at: at, reset: reset, used: week.usedPercent)
        guard let previous else { return }
        if previous.reset == reset {
            guard calendar.isDate(previous.at, inSameDayAs: at), week.usedPercent >= previous.used else { return }
            totals[day, default: 0] += week.usedPercent - previous.used
        } else if previous.reset <= at, calendar.isDate(previous.reset, inSameDayAs: at),
                  reset.timeIntervalSince(at) <= 7 * 86_400 {
            totals[day, default: 0] += week.usedPercent
        }
    }

    public func days(ending now: Date, calendar: Calendar = .current) -> [(date: Date, used: Double?)] {
        let today = calendar.startOfDay(for: now)
        return (-6...0).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
            return (date, totals[date])
        }
    }

    public static var cacheURL: URL { PulsePaths.supportDirectory.appending(path: "codex-daily.json") }

    public static func load(profile: CodexLimitsRefresh.Profile, from url: URL = cacheURL, now: Date = Date()) -> Self {
        histories(from: url, now: now).first { $0.profile == profile } ?? Self(profile: profile)
    }

    private static func histories(from url: URL, now: Date) -> [Self] {
        guard let data = try? Data(contentsOf: url),
              let histories = try? JSONDecoder().decode([Self].self, from: data) else { return [] }
        return histories.filter { history in
            guard let at = history.last?.at else { return false }
            return at <= now && now.timeIntervalSince(at) < 7 * 86_400
        }
    }

    public func save(to url: URL = Self.cacheURL) {
        guard let at = last?.at else { return }
        var histories = Self.histories(from: url, now: at).filter { $0.profile != profile }
        histories.append(self)
        guard let data = try? JSONEncoder().encode(histories) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
