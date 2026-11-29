import Foundation

/// Storing Orca's usage readings (contract B5.4) and the plan they carry.
extension OrcaSync {
    func applyUsage(_ list: OrcaAccountList, byOrcaId: [String: Account], now: Date,
                    changes: [OrcaSyncChange]) async -> [OrcaSyncChange] {
        var applied: [OrcaSyncChange] = []
        for reading in OrcaUsageSource.readings(from: list, now: now) {
            let accountId: String
            switch reading.owner {
            case .systemDefault:
                accountId = Account.systemId
            case .orca(let orcaId):
                guard let account = byOrcaId[orcaId], !account.removedInOrca else { continue }
                accountId = account.id
            }
            do {
                if let plan = reading.plan, try await updatePlan(plan, of: accountId, now: now),
                   !changes.contains(.added(accountId)), !changes.contains(.updated(accountId)) {
                    applied.append(.updated(accountId))
                }
                var snapshot = reading.snapshot
                snapshot.accountId = accountId
                guard try await isNew(snapshot) else { continue }
                try await vault.append(snapshot)
                lastStored[accountId] = (snapshot.fetchedAt, snapshot.status)
                applied.append(.usageUpdated(accountId))
            } catch {
                log.error("Orca sync: usage of \(accountId) not stored (\(error))")
            }
        }
        return applied
    }

    private func updatePlan(_ plan: String, of accountId: String, now: Date) async throws -> Bool {
        guard var account = try await vault.account(id: accountId), account.plan != plan else { return false }
        account.plan = plan
        account.updatedAt = now
        try await vault.save(account)
        return true
    }

    private func isNew(_ snapshot: UsageSnapshot) async throws -> Bool {
        func same(_ fetchedAt: Date, _ status: UsageStatus) -> Bool {
            // An unknown reading carries no numbers and no Orca time, so another one adds nothing.
            status == snapshot.status
                && (status == .unknown || abs(fetchedAt.timeIntervalSince(snapshot.fetchedAt)) < 0.001)
        }
        if let last = lastStored[snapshot.accountId], same(last.fetchedAt, last.status) { return false }
        if let latest = try await vault.latestUsage(accountId: snapshot.accountId), latest.source == .orca,
           same(latest.fetchedAt, latest.status) {
            return false
        }
        return true
    }

}
