import Foundation

/// Why a Claude Code switch was refused or failed (contract K1).
enum CodeSwitchError: Error, Equatable {
    /// `orca` isn't a switch origin: Orca's own changes arrive through `OrcaSync`.
    case invalidOrigin
    case unknownAccount
    /// Hidden because Orca removed it.
    case removedInOrca
    /// A non-System account without a Claude Code profile.
    case noProfile
    /// The profile's config dir is not a folder.
    case profileMissing
    /// Orca refused the selection or didn't answer; the text is redacted.
    case backendFailed(String)
    case pointerFailed
    case storeFailed
}

/// What observers (UI, widget, *On switch*) are told after a switch (contract K1.7).
struct CodeSwitchOutcome: Sendable, Equatable {
    let accountId: String
    /// nil = System default.
    let configDir: URL?
    let changedBy: ChangedBy
    let succeeded: Bool
}

/// What a reconcile with Orca did (contract K3).
enum ReconcileResult: Sendable, Equatable {
    case orcaNotRunning, readFailed, unchanged
    /// Switchboard's newer selection was selected in Orca.
    case pushed(String)
    case pushFailed(String)
    /// Orca's newer selection now drives the pointer.
    case appliedOrcaSelection(String)
}

/// The one place a Claude Code switch happens: Orca first when it owns the account, then the pointer (SPEC §4, §4c).
/// The app keeps one instance and reads Orca only through `syncOrca`/`pollOrca`, so the pointer and the active state
/// have one owner: switches, reconciles, Orca syncs and repairs run one at a time.
actor CodeProvider {
    let vault: Vault
    let pointer: Pointer
    let resolver: BackendResolver
    let profiles: ProfileManager
    let clock: any WallClock
    let log: AppLog
    private var streams: [UUID: AsyncStream<CodeSwitchOutcome>.Continuation] = [:]
    /// Problems already logged, so a state that repeats on every step is logged once.
    private var loggedOnce = Set<String>()
    /// The last switch or reconcile queued; actor methods interleave at every `await`, so each waits for it.
    private var queue: Task<Void, Never>?
    private var failActiveStateSaves = false
    /// A rollback of the active state that couldn't be stored; the repair stores it before it touches the pointer.
    var owedRollback: ActiveState?
    /// Claims the `OrcaSync` this provider runs, so nothing else reads Orca through it (contract K1.6); private, so
    /// only this file's queued steps hold it.
    private let orcaSyncOwner = OrcaSyncOwner()
    /// The debounced Orca sync waiting to run (`triggerOrcaSync`).
    var pendingTrigger: Task<Void, Never>?

    init(root: FileSystemRoot, vault: Vault, resolver: BackendResolver, profiles: ProfileManager,
         clock: any WallClock, log: AppLog = AppLog(category: "code-provider")) {
        self.vault = vault
        pointer = Pointer(root: root)
        self.resolver = resolver
        self.profiles = profiles
        self.clock = clock
        self.log = log
    }

    /// Every later switch that ran, and every Orca selection applied, in the order they happened (contract K1.7).
    /// A stream is read by its own task, so an observer may start another switch.
    func outcomes() -> AsyncStream<CodeSwitchOutcome> {
        let (stream, continuation) = AsyncStream.makeStream(of: CodeSwitchOutcome.self)
        let id = UUID()
        streams[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { await self?.dropStream(id) } }
        return stream
    }

    /// Switches Claude Code to `accountId` (contract K1); throws `CodeSwitchError`.
    @discardableResult
    func switchTo(accountId: String, origin: ChangedBy) async throws -> SwitchEvent {
        try await enqueue { await self.runSwitch(accountId: accountId, origin: origin) }.get()
    }

    /// Points the pointer at the stored active account when they disagree (contract K1.9); call on launch.
    func repairPointer() async {
        await enqueue { _ = await self.repairNow() }
    }

    /// Reads Orca's account list into the store through `OrcaSync` when Orca runs (contract K1.6, B4).
    func syncOrca(sync: OrcaSync) async -> [OrcaSyncChange] {
        await enqueue { await self.runSync(sync) }
    }

    /// Syncs every `intervalSeconds` until the task is cancelled (contract B4.6).
    func pollOrca(sync: OrcaSync, intervalSeconds: Int) async {
        while !Task.isCancelled {
            _ = await syncOrca(sync: sync)
            do {
                try await clock.sleep(seconds: Double(intervalSeconds))
            } catch {
                return
            }
        }
    }

    /// Every listed account, System default first (contract K2.1).
    func accounts() async throws -> [Account] {
        let accounts = try await vault.accounts()
        return accounts.filter { $0.id == Account.systemId } + accounts.filter { $0.id != Account.systemId }
    }

    /// Only Switchboard's own accounts can be removed here: System default never, Orca's in Orca.
    nonisolated static func isRemovable(_ account: Account) -> Bool {
        account.owner == .switchboard
    }

    /// Checks an account's profile (contract K5.2) and stores the result; nil for System default, which isn't checked.
    func refreshStatus(accountId: String) async throws -> ProfileStatus? {
        guard let account = try await vault.account(id: accountId) else { throw CodeSwitchError.unknownAccount }
        if account.id == Account.systemId { return nil }
        guard let profile = try await vault.codeProfile(accountId: account.id) else { throw CodeSwitchError.noProfile }
        let status = try await profiles.status(of: account, configDir: URL(fileURLWithPath: profile.configDir))
        // Read again: Orca may have moved the home meanwhile, and this result is for the old folder.
        guard var latest = try await vault.codeProfile(accountId: account.id),
              latest.configDir == profile.configDir else { return status }
        latest.status = status
        latest.lastVerifiedAt = clock.now()
        try await vault.save(latest)
        return status
    }

    /// Makes storing the active state fail, to test what a failed store write leaves.
    func failActiveStateSavesForTesting(_ fail: Bool) {
        failActiveStateSaves = fail
    }

    // MARK: Queue and observers

    func enqueue<Value: Sendable>(_ body: @escaping @Sendable () async -> Value) async -> Value {
        let previous = queue
        let task = Task {
            await previous?.value
            return await body()
        }
        queue = Task { _ = await task.value }
        return await task.value
    }

    /// Called inside the queue, so every stream sees outcomes in the order the steps ran.
    func publish(_ outcome: CodeSwitchOutcome) {
        for continuation in streams.values { continuation.yield(outcome) }
    }

    private func dropStream(_ id: UUID) {
        streams[id] = nil
    }

    func logOnce(_ key: String, _ message: String) {
        if loggedOnce.insert(key).inserted { log.error(message) }
    }

    /// Lets `key` be logged again once its problem has cleared.
    func resolvedLogOnce(_ key: String) {
        loggedOnce.remove(key)
    }

    // MARK: Switch

    private struct Target: Sendable {
        let account: Account
        let configDir: URL?
    }

    private func runSwitch(accountId: String, origin: ChangedBy) async -> Result<SwitchEvent, CodeSwitchError> {
        guard await repairNow() else { return .failure(.storeFailed) }
        let target: Target
        let previous: ActiveState?
        do {
            target = try await checkedTarget(accountId: accountId, origin: origin)
            previous = try await vault.activeState(.code)
        } catch {
            return .failure(error as? CodeSwitchError ?? .storeFailed)
        }
        let useOrca = (try? await vault.settings().useOrca) ?? AppSettings().useOrca
        let backend = await resolver.backend(for: target.account, useOrca: useOrca)
        let state = ActiveState(surface: .code, accountId: target.account.id, since: clock.now(), changedBy: origin)
        let failure: CodeSwitchError?
        if backend.via == .orca {
            failure = await switchThroughOrca(backend, to: target, state: state, previous: previous)
        } else {
            failure = await switchNatively(to: target, state: state, previous: previous)
        }
        let event = await record(via: backend.via, from: previous?.accountId, toAccount: target.account.id,
                                 failure: failure)
        publish(CodeSwitchOutcome(accountId: target.account.id, configDir: target.configDir, changedBy: origin,
                                  succeeded: failure == nil))
        if let failure {
            log.error("Code switch to \(target.account.id) failed (\(failure))")
            return .failure(failure)
        }
        log.info("Code switched to \(target.account.id) via \(backend.via.rawValue)")
        return .success(event)
    }

    /// The account and its config dir, or the K1.1 refusal; nothing is written before this passes.
    private func checkedTarget(accountId: String, origin: ChangedBy) async throws -> Target {
        guard origin != .orca else { throw CodeSwitchError.invalidOrigin }
        let found: Account?
        do {
            found = try await vault.account(id: accountId)
        } catch {
            throw CodeSwitchError.storeFailed
        }
        guard let account = found else { throw CodeSwitchError.unknownAccount }
        guard !account.removedInOrca else { throw CodeSwitchError.removedInOrca }
        if account.id == Account.systemId { return Target(account: account, configDir: nil) }
        let stored: CodeProfile?
        do {
            stored = try await vault.codeProfile(accountId: account.id)
        } catch {
            throw CodeSwitchError.storeFailed
        }
        guard let profile = stored else { throw CodeSwitchError.noProfile }
        guard Self.isFolder(profile.configDir) else { throw CodeSwitchError.profileMissing }
        return Target(account: account, configDir: URL(fileURLWithPath: profile.configDir))
    }

    /// Pointer, then state; a state that can't be stored puts the pointer back (contract K1.3).
    private func switchNatively(to target: Target, state: ActiveState,
                                previous: ActiveState?) async -> CodeSwitchError? {
        do {
            try pointer.write(configDir: target.configDir)
        } catch {
            return .pointerFailed
        }
        do {
            try await saveActiveState(state)
        } catch {
            await pointBack(to: previous)
            return .storeFailed
        }
        return nil
    }

    /// State, then Orca, then pointer (contract K1.4): with the state stored first, an `OrcaSync` read that sees
    /// Orca's new selection finds that account already active and applies nothing.
    private func switchThroughOrca(_ backend: any CodeBackend, to target: Target, state: ActiveState,
                                   previous: ActiveState?) async -> CodeSwitchError? {
        do {
            try await saveActiveState(state)
        } catch {
            return .storeFailed
        }
        do {
            try await backend.select(target.account)
        } catch {
            await putBack(previous)
            return .backendFailed(Redaction.redact(String(describing: error)))
        }
        do {
            try pointer.write(configDir: target.configDir)
        } catch {
            // Orca and the stored state agree on the target; the next queued step repairs the pointer (K1.9).
            return .pointerFailed
        }
        return nil
    }

    func saveActiveState(_ state: ActiveState) async throws {
        if failActiveStateSaves { throw VaultError.storageFailed }
        try await vault.save(state)
    }

    /// Stores `previous` again; none stored means System default, as the pointer reads it.
    private func putBack(_ previous: ActiveState?) async {
        let state = previous ?? ActiveState(surface: .code, accountId: Account.systemId, since: clock.now(),
                                            changedBy: .switchboard)
        do {
            try await saveActiveState(state)
        } catch {
            owedRollback = state
            log.error("Code switch: the previous active account couldn't be stored again (\(error)); retrying")
        }
    }

    /// Points new launches back at `previous` (System default when none).
    func pointBack(to previous: ActiveState?) async {
        do {
            var configDir: URL?
            if let previous, previous.accountId != Account.systemId {
                guard let profile = try await vault.codeProfile(accountId: previous.accountId) else {
                    log.error("Code switch: the previous account has no profile; pointer left as it is")
                    return
                }
                configDir = URL(fileURLWithPath: profile.configDir)
            }
            try pointer.write(configDir: configDir)
        } catch {
            log.error("Code switch: the pointer couldn't be put back (\(error))")
        }
    }

    /// Appends one Code `SwitchEvent`. Its time is later than the newest stored one, so "newest" is never a tie.
    @discardableResult
    func record(via: SwitchVia, from: String?, toAccount: String,
                failure: CodeSwitchError?) async -> SwitchEvent {
        var time = clock.now()
        if let newest = try? await vault.recentSwitchEvents(limit: 1).first, newest.occurredAt >= time {
            time = newest.occurredAt.addingTimeInterval(0.001)
        }
        let event = SwitchEvent(id: UUID().uuidString, occurredAt: time, surface: .code, via: via,
                                fromAccountId: from, toAccountId: toAccount,
                                result: failure == nil ? .succeeded : .failed, restarted: 0, keptRunning: 0,
                                error: failure.map(Self.text))
        do {
            try await vault.append(event)
        } catch {
            log.error("Code switch: the event couldn't be stored (\(error))")
        }
        return event
    }

    private static func text(_ failure: CodeSwitchError) -> String {
        switch failure {
        case .backendFailed(let text): "Orca: \(text)"
        case .pointerFailed: "the pointer couldn't be written"
        case .storeFailed: "the active account couldn't be stored"
        default: String(describing: failure)
        }
    }
}

// Orca syncs through the claimed `OrcaSync`; in this file, so only it holds the private claim token.
extension CodeProvider {
    private func runSync(_ sync: OrcaSync) async -> [OrcaSyncChange] {
        guard await claimOrca(sync) else { return [] }
        guard await repairNow() else { return [] }
        guard let backend = await runningOrca() else { return [] }
        let changes: [OrcaSyncChange]
        do {
            changes = try await sync.sync(using: backend, as: orcaSyncOwner)
        } catch {
            log.error("Orca sync: read failed (\(error))")
            return []
        }
        for change in changes {
            if case .activeChanged(_, let current) = change { publish(await orcaOutcome(current)) }
        }
        return changes
    }

    /// Whether this provider runs `sync`; another provider's sync is left alone, so the pointer keeps one owner.
    func claimOrca(_ sync: OrcaSync) async -> Bool {
        if await sync.claim(orcaSyncOwner) { return true }
        logOnce("orca-sync-owner", "Orca sync: another CodeProvider runs this OrcaSync; nothing read")
        return false
    }
}
