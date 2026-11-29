import Foundation

/// An account whose usage is wanted, with what every source needs to find it.
struct UsageTarget: Sendable, Equatable {
    var accountId: String
    /// The account's Claude config dir; nil for a Desktop-only account.
    var configDir: URL?
    /// Seconds between endpoint polls; a reading older than two of these is stale.
    var pollInterval: TimeInterval
    /// The config dir's text as stored (what `Pointer.write` or Orca gave Claude), when the caller has it; a file URL
    /// can't carry text that mixes Unicode forms.
    var configDirPath: String?

    /// The Settings interval for an account with or without running sessions, at least one minute (contract U4.2).
    static func pollInterval(settings: AppSettings, sessionsRunning: Bool) -> TimeInterval {
        let minutes = sessionsRunning ? settings.endpointPollActiveMin : settings.endpointPollInactiveMin
        return TimeInterval(max(1, minutes)) * 60
    }
}

/// One usage source; `read` gives nil when the source has nothing for the account.
protocol UsageProvider: Sendable {
    var source: UsageSource { get }
    func read(_ target: UsageTarget) async -> UsageSnapshot?
}

/// Asks the sources in the fixed order Orca → statusLine → endpoint → Desktop token and stops at the first fresh
/// reading (contract U4.1).
struct UsageSourceChain: Sendable {
    private static let order: [UsageSource] = [.orca, .statusline, .endpoint, .desktopToken]

    private let providers: [any UsageProvider]
    private let clock: any WallClock

    init(providers: [any UsageProvider], clock: any WallClock) {
        self.providers = providers.sorted {
            (Self.order.firstIndex(of: $0.source) ?? Self.order.count)
                < (Self.order.firstIndex(of: $1.source) ?? Self.order.count)
        }
        self.clock = clock
    }

    /// The first fresh reading, else the highest-priority reading any source gave, with staleness applied.
    func read(_ target: UsageTarget) async -> UsageSnapshot? {
        var fallback: UsageSnapshot?
        for provider in providers {
            guard var reading = await provider.read(target) else { continue }
            reading.status = UsageStaleness.status(of: reading, now: clock.now(), interval: target.pollInterval)
            if reading.status == .fresh { return reading }
            if fallback == nil { fallback = reading }
        }
        return fallback
    }
}

/// When a reading is too old to trust (contract U4.2).
enum UsageStaleness {
    /// `stale` for a fresh reading older than two intervals; every other status as it is.
    static func status(of snapshot: UsageSnapshot, now: Date, interval: TimeInterval) -> UsageStatus {
        guard snapshot.status == .fresh, now.timeIntervalSince(snapshot.fetchedAt) > 2 * interval else {
            return snapshot.status
        }
        return .stale
    }
}

/// Claude Desktop's token on the usage endpoint, for Desktop-only accounts: gives nothing until held spike S5
/// confirms where that token lives. [verify S5]
struct DesktopTokenUsageProvider: UsageProvider {
    var source: UsageSource { .desktopToken }

    func read(_ target: UsageTarget) async -> UsageSnapshot? { nil }
}
