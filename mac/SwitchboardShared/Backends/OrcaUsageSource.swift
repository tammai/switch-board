import Foundation

/// Whose usage an Orca block describes.
public enum OrcaUsageOwner: Hashable, Sendable {
    /// The System default login (`authProvenance: system`).
    case systemDefault
    /// An Orca account, by Orca's id.
    case orca(String)
}

/// One account's usage as Orca reports it.
public struct OrcaUsageReading: Sendable, Equatable {
    /// Whose usage it is.
    public let owner: OrcaUsageOwner
    /// The reading, with `accountId` empty until the caller maps the owner to a Switchboard account.
    public let snapshot: UsageSnapshot
    /// Orca's `planType`, when the block had one.
    public let plan: String?
}

/// The Orca usage source: usage readings from the unfiltered account list (contract B5).
public enum OrcaUsageSource {
    /// Every block whose owner is certain; `now` dates a block that has no usable `updatedAt`.
    public static func readings(from list: OrcaAccountList, now: Date) -> [OrcaUsageReading] {
        var found: [(owner: OrcaUsageOwner, block: OrcaUsageBlock?)] = []
        if let claude = list.rateLimits?.claude?.value, let owner = owner(of: claude.usageMetadata?.authProvenance) {
            found.append((owner, claude))
        }
        for entry in list.rateLimits?.inactiveClaudeAccounts ?? [] {
            guard let inactive = entry.value else { continue }
            let block = inactive.rateLimits.value
            if let provenance = block?.usageMetadata?.authProvenance, provenance != "profile:\(inactive.accountId)" {
                continue
            }
            found.append((.orca(inactive.accountId), block))
        }
        // Two blocks for one account can't both be right, and there is no way to tell which is.
        var counts: [OrcaUsageOwner: Int] = [:]
        for item in found { counts[item.owner, default: 0] += 1 }
        return found.filter { counts[$0.owner] == 1 }.map { reading(owner: $0.owner, block: $0.block, now: now) }
    }

    private static func owner(of provenance: String?) -> OrcaUsageOwner? {
        guard let provenance else { return nil }
        if provenance == "system" { return .systemDefault }
        let prefix = "profile:"
        guard provenance.hasPrefix(prefix), provenance.count > prefix.count else { return nil }
        return .orca(String(provenance.dropFirst(prefix.count)))
    }

    private static func reading(owner: OrcaUsageOwner, block: OrcaUsageBlock?, now: Date) -> OrcaUsageReading {
        var snapshot = UsageSnapshot(id: nil, accountId: "", source: .orca, fiveHourPct: nil, sevenDayPct: nil,
                                     scopedWeekly: nil, extraUsage: nil, fiveHourResetsAt: nil, sevenDayResetsAt: nil,
                                     fetchedAt: now, status: .unknown, raw: nil)
        guard let block else { return OrcaUsageReading(owner: owner, snapshot: snapshot, plan: nil) }
        snapshot.fetchedAt = block.updatedAt?.date ?? now
        snapshot.raw = block.raw.text
        snapshot.status = status(of: block)
        if snapshot.status != .unknown {
            snapshot.fiveHourPct = percent(block.session)
            snapshot.fiveHourResetsAt = block.session?.resetsAt?.date
            snapshot.sevenDayPct = percent(block.weekly)
            snapshot.sevenDayResetsAt = block.weekly?.resetsAt?.date
            snapshot.scopedWeekly = block.fableWeekly.map {
                [ScopedWeeklyUsage(model: "fable", pct: percent($0), resetsAt: $0.resetsAt?.date)]
            }
            if let extra = block.extraUsage, extra.value != .null { snapshot.extraUsage = extra.text }
        }
        return OrcaUsageReading(owner: owner, snapshot: snapshot, plan: block.planType)
    }

    private static func status(of block: OrcaUsageBlock) -> UsageStatus {
        switch block.status {
        case "ok": .fresh
        // Orca's text for stale-token is "updates the next time Claude runs": not proof of sign-out [verify S10].
        case "error": block.usageMetadata?.failureKind == "stale-token" ? .unknown : .stale
        default: .unknown
        }
    }

    private static func percent(_ window: OrcaUsageBlock.Window?) -> Double? {
        guard let value = window?.usedPercent, (0...100).contains(value) else { return nil }
        return value
    }
}

/// Orca's usage as a source of the usage chain: the account's newest reading `OrcaSync` stored, so usage never reads
/// Orca outside `CodeProvider`'s queue (contract U4.1, K1.6).
struct OrcaUsageProvider: UsageProvider {
    let vault: Vault
    let log: AppLog

    init(vault: Vault, log: AppLog = AppLog(category: "usage")) {
        self.vault = vault
        self.log = log
    }

    var source: UsageSource { .orca }

    func read(_ target: UsageTarget) async -> UsageSnapshot? {
        do {
            return try await vault.latestUsage(accountId: target.accountId, source: .orca)
        } catch {
            log.error("Orca usage of \(target.accountId) not read: \(error)")
            return nil
        }
    }
}
