import Foundation

/// The usage window a threshold event is about.
enum UsageWindowKind: String, Sendable {
    case fiveHour, sevenDay
}

/// An account's figure rose past a notification threshold (contract U5).
struct UsageThresholdEvent: Equatable, Sendable {
    var accountId: String
    var window: UsageWindowKind
    var threshold: Int
    var pct: Double
    /// The other account with the most headroom, to offer *Switch* to.
    var suggestedAccountId: String?
}

/// Remembers the highest threshold each account and window reached, so each crossing fires once.
struct UsageThresholdTracker: Sendable {
    private struct Key: Hashable {
        let accountId: String
        let window: UsageWindowKind
    }

    private let thresholds: [Int]
    private var reached: [Key: Int] = [:]

    init(thresholds: [Int]) {
        self.thresholds = thresholds.filter { (1...100).contains($0) }.sorted()
    }

    /// The events for crossings in `snapshots` (one reading per account; only fresh ones count).
    mutating func update(_ snapshots: [UsageSnapshot]) -> [UsageThresholdEvent] {
        var events: [UsageThresholdEvent] = []
        for snapshot in snapshots where snapshot.status == .fresh {
            for (window, pct) in [(UsageWindowKind.fiveHour, snapshot.fiveHourPct),
                                  (.sevenDay, snapshot.sevenDayPct)] {
                guard let pct else { continue }
                let key = Key(accountId: snapshot.accountId, window: window)
                let level = thresholds.last { pct >= Double($0) }
                defer { reached[key] = level }
                guard let level, level > reached[key] ?? 0 else { continue }
                events.append(UsageThresholdEvent(accountId: snapshot.accountId, window: window, threshold: level,
                                                  pct: pct, suggestedAccountId: suggestion(for: snapshot.accountId,
                                                                                           below: pct,
                                                                                           in: snapshots)))
            }
        }
        return events
    }

    private func suggestion(for accountId: String, below pct: Double, in snapshots: [UsageSnapshot]) -> String? {
        snapshots
            .filter { $0.accountId != accountId && $0.status == .fresh }
            .compactMap { other -> (id: String, used: Double)? in
                let known = [other.fiveHourPct, other.sevenDayPct].compactMap { $0 }
                guard let used = known.max(), used < pct else { return nil }
                return (other.accountId, used)
            }
            .min { ($0.used, $0.id) < ($1.used, $1.id) }?
            .id
    }
}
