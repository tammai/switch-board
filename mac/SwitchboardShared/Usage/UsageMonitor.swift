import Foundation

/// Reads every account through the source chain, keeps new readings in the Vault and reports threshold crossings;
/// the app decides when to call it.
actor UsageMonitor {
    /// What makes a reading "the same one again" (contract U4.3).
    private struct ReadingKey: Equatable {
        let status: UsageStatus
        /// nil for a reading with no figures: a repeat of "nothing known" is not news, whatever its time.
        let fetchedAt: Date?

        init(_ reading: UsageSnapshot) {
            status = reading.status
            let hasFigures = reading.fiveHourPct != nil || reading.sevenDayPct != nil
                || reading.scopedWeekly?.contains { $0.pct != nil } == true
            fetchedAt = hasFigures ? reading.fetchedAt : nil
        }

        static func == (lhs: ReadingKey, rhs: ReadingKey) -> Bool {
            guard lhs.status == rhs.status else { return false }
            switch (lhs.fetchedAt, rhs.fetchedAt) {
            case (nil, nil): return true
            // The Vault keeps dates to the millisecond, so a reading read back is up to 1 ms off.
            case let (left?, right?): return abs(left.timeIntervalSince(right)) < 0.001
            default: return false
            }
        }
    }

    private struct SourceKey: Hashable {
        let accountId: String
        let source: UsageSource
    }

    private let vault: Vault
    private let chain: UsageSourceChain
    private let log: AppLog
    private var tracker: UsageThresholdTracker
    private var stored: [SourceKey: ReadingKey] = [:]
    private var seeded: Set<String> = []
    private var running: Task<[UsageThresholdEvent], Never>?

    init(vault: Vault, chain: UsageSourceChain, thresholds: [Int], log: AppLog = AppLog(category: "usage")) {
        self.vault = vault
        self.chain = chain
        self.log = log
        tracker = UsageThresholdTracker(thresholds: thresholds)
    }

    /// Reads `targets` once and returns the threshold events their readings raise; overlapping calls run in turn.
    func refresh(_ targets: [UsageTarget]) async -> [UsageThresholdEvent] {
        let previous = running
        let task = Task {
            _ = await previous?.value
            return await self.refreshNow(targets)
        }
        running = task
        return await task.value
    }

    private func refreshNow(_ targets: [UsageTarget]) async -> [UsageThresholdEvent] {
        var readings: [UsageSnapshot] = []
        for target in targets {
            guard let reading = await chain.read(target) else { continue }
            readings.append(reading)
            await store(reading)
        }
        return tracker.update(readings)
    }

    /// Stores a reading unless it repeats the last one stored for its account and source. Orca's readings come from
    /// the store already (`OrcaSync` writes them), so they are never stored again.
    private func store(_ reading: UsageSnapshot) async {
        guard reading.source != .orca else { return }
        await seedFromVault(reading.accountId, around: reading.fetchedAt)
        let sourceKey = SourceKey(accountId: reading.accountId, source: reading.source)
        let key = ReadingKey(reading)
        guard stored[sourceKey] != key else { return }
        do {
            try await vault.append(reading)
            stored[sourceKey] = key
        } catch {
            log.error("usage reading for \(reading.accountId) not stored: \(error)")
        }
    }

    /// After a restart, each source's newest stored row stands for what was last stored for it. Rows older than the
    /// 7-day window plus a day can't repeat a current reading, so only those are read.
    private func seedFromVault(_ accountId: String, around reading: Date) async {
        guard !seeded.contains(accountId) else { return }
        seeded.insert(accountId)
        do {
            let since = reading.addingTimeInterval(-8 * 86_400)
            for row in try await vault.usageHistory(accountId: accountId, since: since) {
                stored[SourceKey(accountId: accountId, source: row.source)] = ReadingKey(row)
            }
        } catch {
            log.error("usage history for \(accountId) not read: \(error)")
        }
    }
}
