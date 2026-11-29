import Foundation

/// One change a sync applied, for the UI, widget and *On switch* to act on.
public enum OrcaSyncChange: Sendable, Equatable {
    /// A new Orca account was listed (Switchboard id).
    case added(String)
    /// An Orca account's identity, profile home or plan changed.
    case updated(String)
    /// An account removed in Orca was hidden; its history is kept.
    case hidden(String)
    /// A hidden account is back in Orca.
    case restored(String)
    /// A new usage reading was stored.
    case usageUpdated(String)
    /// Orca switched the active account; the pointer now follows it.
    case activeChanged(previous: String?, current: String)
}

/// One-way mirror of Orca's accounts, selection and usage into the Vault (SPEC §4d, contract B4).
public actor OrcaSync {
    /// Triggers closer together than this are read once.
    public static let defaultDebounceSeconds = 2.0

    let vault: Vault
    private let pointer: Pointer
    private let clock: any WallClock
    let log: AppLog
    private let debounceSeconds: Double
    /// Orca's selection as last applied; nil until the first read that names one (the baseline).
    private var appliedSelection: OrcaSelection?
    private var pendingTrigger: Task<Void, Never>?
    /// The last sync or apply queued; each waits for it, because actor methods interleave at every `await`.
    private var queue: Task<Void, Never>?
    /// The active account whose home moved, and its new home, until the pointer follows it.
    private var pendingHomeMove: (accountId: String, home: String)?
    /// Problems already logged, so a state that repeats every poll is logged once.
    private var loggedOnce = Set<String>()
    private var failActiveStateSaves = false
    /// The `CodeProvider` that runs this sync, once one has; the pointer and the active state then have that one owner.
    private var owner: OrcaSyncOwner?
    /// The last Orca reading stored per account, so readings from other sources in between don't cause duplicates.
    var lastStored: [String: (fetchedAt: Date, status: UsageStatus)] = [:]

    /// A sync writing to `vault` and `pointer`.
    public init(vault: Vault, pointer: Pointer, clock: any WallClock, log: AppLog = AppLog(category: "orca-sync"),
                debounceSeconds: Double = OrcaSync.defaultDebounceSeconds) {
        self.vault = vault
        self.pointer = pointer
        self.clock = clock
        self.log = log
        self.debounceSeconds = debounceSeconds
    }

    /// Reads Orca's account list and applies it; a failed read applies nothing and throws, and so does a call once a
    /// `CodeProvider` has claimed this sync (`ownedByCodeProvider`). The read is queued with its
    /// apply, so a slow read can't be applied after a newer one.
    public func sync(using backend: OrcaBackend) async throws -> [OrcaSyncChange] {
        try refuseWhenOwned()
        return try await syncNow(using: backend)
    }

    /// Takes this sync for `claimant`; false when another owner already has it. The first claim returns only after
    /// every sync already queued has applied, so none of them runs beside the owner's first step.
    func claim(_ claimant: OrcaSyncOwner) async -> Bool {
        if owner == nil {
            owner = claimant
            pendingTrigger?.cancel()
            pendingTrigger = nil
            await queue?.value
        }
        return owner === claimant
    }

    /// `sync(using:)` for the owner that claimed this sync.
    func sync(using backend: OrcaBackend, as claimant: OrcaSyncOwner) async throws -> [OrcaSyncChange] {
        guard owner === claimant else { throw OrcaSyncError.ownedByCodeProvider }
        return try await syncNow(using: backend)
    }

    private func refuseWhenOwned() throws {
        guard owner != nil else { return }
        logOnce("owned", "Orca sync: called around the CodeProvider that runs it; nothing read")
        throw OrcaSyncError.ownedByCodeProvider
    }

    private func syncNow(using backend: OrcaBackend) async throws -> [OrcaSyncChange] {
        let outcome: Result<[OrcaSyncChange], any Error> = await enqueue {
            do {
                return .success(await self.applyNow(try await backend.accountList()))
            } catch {
                return .failure(error)
            }
        }
        return try outcome.get()
    }

    /// Asks for a sync after the debounce; triggers while one is pending share it. Await the task to wait for it.
    /// Does nothing once a `CodeProvider` has claimed this sync.
    @discardableResult
    public func trigger(using backend: OrcaBackend) -> Task<Void, Never> {
        if (try? refuseWhenOwned()) == nil { return Task {} }
        if let pendingTrigger { return pendingTrigger }
        let task = Task { [clock, debounceSeconds] in
            try? await clock.sleep(seconds: debounceSeconds)
            await self.runTrigger(using: backend)
        }
        pendingTrigger = task
        return task
    }

    /// Syncs every `intervalSeconds` until the task is cancelled; a failed read is logged and retried next time.
    /// Returns once a `CodeProvider` has claimed this sync.
    public func poll(using backend: OrcaBackend, intervalSeconds: Int) async {
        if (try? refuseWhenOwned()) == nil { return }
        while !Task.isCancelled {
            do {
                _ = try await sync(using: backend)
            } catch OrcaSyncError.ownedByCodeProvider {
                return
            } catch {
                log.error("Orca sync: read failed (\(error)); retrying in \(intervalSeconds) s")
            }
            do {
                try await clock.sleep(seconds: Double(intervalSeconds))
            } catch {
                return
            }
        }
    }

    /// Applies a list read from Orca as a diff and returns what changed; applies run one at a time, in call order.
    public func apply(_ list: OrcaAccountList) async -> [OrcaSyncChange] {
        await enqueue { await self.applyNow(list) }
    }

    private func enqueue<Value: Sendable>(_ body: @escaping @Sendable () async -> Value) async -> Value {
        let previous = queue
        let task = Task {
            await previous?.value
            return await body()
        }
        queue = Task { _ = await task.value }
        return await task.value
    }

    /// Logs `message` the first time `key` comes up.
    private func logOnce(_ key: String, _ message: String) {
        if loggedOnce.insert(key).inserted { log.error(message) }
    }

    /// Makes saving the active state fail, to test what a failed store write leaves.
    func failActiveStateSavesForTesting(_ fail: Bool) {
        failActiveStateSaves = fail
    }

    private func applyNow(_ list: OrcaAccountList) async -> [OrcaSyncChange] {
        let now = clock.now()
        let known: [Account]
        do {
            known = try await vault.accounts(includingRemoved: true)
        } catch {
            log.error("Orca sync: the store can't be read (\(error)); nothing applied")
            return []
        }
        let (accountChanges, movedHomes) = await applyAccounts(list, known: known, now: now)
        var changes = accountChanges
        await followMovedHome(movedHomes)
        let byOrcaId = await orcaAccounts()
        changes += await applyUsage(list, byOrcaId: byOrcaId, now: now, changes: changes)
        if let change = await applySelection(list.selection, byOrcaId: byOrcaId, now: now) {
            changes.append(change)
        }
        return changes
    }

    private func runTrigger(using backend: OrcaBackend) async {
        pendingTrigger = nil
        do {
            _ = try await sync(using: backend)
        } catch {
            log.error("Orca sync: read failed (\(error))")
        }
    }

    private func orcaAccounts() async -> [String: Account] {
        let accounts = (try? await vault.accounts(includingRemoved: true)) ?? []
        var byOrcaId: [String: Account] = [:]
        for account in accounts where account.owner == .orca {
            if let orcaId = account.orcaAccountId { byOrcaId[orcaId] = account }
        }
        return byOrcaId
    }

    // MARK: Accounts

    /// Returns the changes and the new home of every existing account whose home moved.
    private func applyAccounts(_ list: OrcaAccountList, known: [Account],
                               now: Date) async -> ([OrcaSyncChange], [String: String]) {
        var byOrcaId: [String: Account] = [:]
        for account in known where account.owner == .orca {
            if let orcaId = account.orcaAccountId { byOrcaId[orcaId] = account }
        }
        var changes: [OrcaSyncChange] = []
        var movedHomes: [String: String] = [:]
        var seen = Set<String>()
        for orcaAccount in list.accounts {
            guard seen.insert(orcaAccount.id).inserted else {
                logOnce("twice:\(orcaAccount.id)",
                        "Orca sync: account \(orcaAccount.id) is listed twice; the second entry is ignored")
                continue
            }
            let existing = byOrcaId[orcaAccount.id]
            let (change, moved) = await applyOne(orcaAccount, existing: existing,
                                                 systemDefaultHome: list.systemDefaultHome, now: now)
            if let change { changes.append(change) }
            if moved, let existing { movedHomes[existing.id] = orcaAccount.home }
        }
        for (orcaId, account) in byOrcaId where !seen.contains(orcaId) && !account.removedInOrca {
            var hidden = account
            hidden.removedInOrca = true
            hidden.updatedAt = now
            hidden.orcaSyncedAt = now
            do {
                try await vault.save(hidden)
                changes.append(.hidden(account.id))
            } catch {
                log.error("Orca sync: account \(account.id) could not be hidden (\(error))")
            }
        }
        return (changes, movedHomes)
    }

    private func applyOne(_ orcaAccount: OrcaAccount, existing: Account?, systemDefaultHome: String?,
                          now: Date) async -> (OrcaSyncChange?, Bool) {
        // A profile in the System default's own folder would be System default under another name.
        if orcaAccount.home == systemDefaultHome {
            logOnce("system-home:\(orcaAccount.id)",
                    "Orca sync: account \(orcaAccount.id) uses the System default's folder; not listed")
            return (nil, false)
        }
        do {
            return try await upsert(orcaAccount, existing: existing, now: now)
        } catch Skip.homeInUse {
            logOnce("home:\(orcaAccount.id)",
                    "Orca sync: account \(orcaAccount.id) uses a home another profile has; not listed")
        } catch {
            log.error("Orca sync: account \(orcaAccount.id) not stored (\(error))")
        }
        return (nil, false)
    }

    /// When Orca moves the home of the active Code account, new launches must use the new folder; a failed pointer
    /// write is retried on every later apply while that account stays active.
    private func followMovedHome(_ movedHomes: [String: String]) async {
        do {
            guard let active = try await vault.activeState(.code) else { return }
            if let home = movedHomes[active.accountId] { pendingHomeMove = (active.accountId, home) }
            guard let pending = pendingHomeMove else { return }
            guard pending.accountId == active.accountId else {
                pendingHomeMove = nil
                return
            }
            try pointer.write(configDir: URL(fileURLWithPath: pending.home))
            pendingHomeMove = nil
        } catch {
            log.error("Orca sync: the active account's home moved but the pointer wasn't updated (\(error))")
        }
    }

    private enum Skip: Error {
        /// Another account's profile already uses this home; config dirs are unique.
        case homeInUse
    }

    /// Returns the change, if any, and whether the profile home moved.
    private func upsert(_ listed: OrcaAccount, existing: Account?,
                        now: Date) async throws -> (OrcaSyncChange?, Bool) {
        let accountId = existing?.id ?? UUID().uuidString
        let profile = try await vault.codeProfile(accountId: accountId)
        let homeChanged = profile?.configDir != listed.home
        let profiles = homeChanged ? try await vault.codeProfiles() : []
        if profiles.contains(where: { $0.configDir == listed.home && $0.accountId != accountId }) {
            throw Skip.homeInUse
        }
        var account = existing ?? Account(id: accountId, label: listed.email, color: nil, email: listed.email,
                                          accountUuid: nil, orgUuid: nil, orgName: nil, plan: nil, owner: .orca,
                                          orcaAccountId: listed.id, removedInOrca: false, createdAt: now,
                                          updatedAt: now, orcaSyncedAt: now)
        let before = account
        // The label follows the email only while the user hasn't renamed the account.
        if account.label == account.email { account.label = listed.email }
        account.email = listed.email
        account.orgUuid = listed.organizationUuid
        account.orgName = listed.organizationName
        account.removedInOrca = false
        guard existing == nil || account != before || homeChanged else { return (nil, false) }
        account.updatedAt = now
        account.orcaSyncedAt = now
        try await vault.save(account)
        if homeChanged {
            // Orca manages its homes, so Switchboard claims no shared links in them.
            try await vault.save(CodeProfile(accountId: accountId, configDir: listed.home,
                                             sharedLinks: profile?.sharedLinks ?? [],
                                             shareHistory: profile?.shareHistory ?? false,
                                             status: profile?.status ?? .ready, lastVerifiedAt: now))
        }
        if existing == nil { return (.added(accountId), false) }
        return (before.removedInOrca ? .restored(accountId) : .updated(accountId), homeChanged)
    }

}

// MARK: Selection

extension OrcaSync {

    private func applySelection(_ selected: OrcaSelection, byOrcaId: [String: Account],
                                now: Date) async -> OrcaSyncChange? {
        // An unknown selection says nothing; Orca gives no time for its selection, so the first known read can't say
        // whose change is newer and is only the baseline.
        guard selected != .unknown else { return nil }
        guard let applied = appliedSelection else {
            appliedSelection = selected
            return nil
        }
        guard applied != selected, let target = await target(of: selected, byOrcaId: byOrcaId) else { return nil }
        let current: ActiveState?
        do {
            current = try await vault.activeState(.code)
        } catch {
            log.error("Orca sync: the active account can't be read (\(error)); pointer unchanged")
            return nil
        }
        if current?.accountId == target.accountId {
            appliedSelection = selected
            return nil
        }
        // Pointer first, then the active state; only both together count as applied. If the state can't be stored,
        // the pointer goes back to the stored account so the two never disagree, and the next read retries.
        do {
            try pointer.write(configDir: target.configDir)
        } catch {
            log.error("Orca sync: switch to \(target.accountId) not applied (\(error)); retrying on the next read")
            return nil
        }
        do {
            if failActiveStateSaves { throw VaultError.storageFailed }
            try await vault.save(ActiveState(surface: .code, accountId: target.accountId, since: now, changedBy: .orca))
        } catch {
            log.error("Orca sync: switch to \(target.accountId) not stored (\(error)); retrying on the next read")
            await restorePointer()
            return nil
        }
        appliedSelection = selected
        pendingHomeMove = nil
        return .activeChanged(previous: current?.accountId, current: target.accountId)
    }

    private func target(of selected: OrcaSelection,
                        byOrcaId: [String: Account]) async -> (accountId: String, configDir: URL?)? {
        guard case .account(let orcaId) = selected else { return (Account.systemId, nil) }
        guard let account = byOrcaId[orcaId], !account.removedInOrca else {
            logOnce("selection:\(orcaId)",
                    "Orca sync: Orca selected account \(orcaId), which isn't listed; pointer unchanged")
            return nil
        }
        do {
            guard let profile = try await vault.codeProfile(accountId: account.id) else {
                logOnce("profile:\(account.id)", "Orca sync: account \(account.id) has no profile; pointer unchanged")
                return nil
            }
            return (account.id, URL(fileURLWithPath: profile.configDir))
        } catch {
            log.error("Orca sync: the profile of \(account.id) can't be read (\(error)); pointer unchanged")
            return nil
        }
    }

    /// Points new launches back at the stored active account (System default when none is stored), read afresh so a
    /// switch stored meanwhile is kept.
    private func restorePointer() async {
        do {
            let state = try await vault.activeState(.code)
            var configDir: URL?
            if let state, state.accountId != Account.systemId {
                guard let profile = try await vault.codeProfile(accountId: state.accountId) else {
                    log.error("Orca sync: the stored active account has no profile; pointer left as it is")
                    return
                }
                configDir = URL(fileURLWithPath: profile.configDir)
            }
            try pointer.write(configDir: configDir)
        } catch {
            log.error("Orca sync: the pointer couldn't be put back (\(error))")
        }
    }
}
