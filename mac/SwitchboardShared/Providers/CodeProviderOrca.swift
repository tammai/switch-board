import Foundation

// Latest change wins when Orca starts (contract K3).
extension CodeProvider {
    /// Call when Orca is seen running (launch, Orca launch), before polling starts: pushes Switchboard's newer
    /// selection to Orca, or follows Orca's newer one. `pushPending: false` never selects in Orca (contract K3.4).
    func reconcileWithOrca(sync: OrcaSync, pushPending: Bool = true) async -> ReconcileResult {
        await enqueue { await self.runReconcile(sync: sync, pushPending: pushPending) }
    }

    /// One Orca sync after the debounce wait, in the queue; triggers during the wait join it (contract K1.10).
    func triggerOrcaSync(sync: OrcaSync) -> Task<Void, Never> {
        if let pendingTrigger { return pendingTrigger }
        let task = Task {
            try? await self.clock.sleep(seconds: OrcaSync.defaultDebounceSeconds)
            await self.endTriggerWait()
            _ = await self.syncOrca(sync: sync)
        }
        pendingTrigger = task
        return task
    }

    private func endTriggerWait() {
        pendingTrigger = nil
    }

    private enum Pending {
        /// Switchboard's change is newer and Orca can select it.
        case push(Account, OrcaSelection)
        /// Switchboard's change is newer but is an account Orca can't select.
        case notPushable
    }

    private func runReconcile(sync: OrcaSync, pushPending: Bool) async -> ReconcileResult {
        guard await claimOrca(sync) else { return .unchanged }
        guard await repairNow() else { return .readFailed }
        guard let backend = await runningOrca() else { return .orcaNotRunning }
        let list: OrcaAccountList
        do {
            list = try await backend.accountList()
        } catch {
            log.error("Orca reconcile: the account list couldn't be read (\(error)); nothing changed")
            return .readFailed
        }
        // Accounts first, without the selection: OrcaSync then lists, hides and moves accounts, but takes no baseline
        // from a selection a push may be about to replace.
        _ = await sync.apply(OrcaAccountList(accounts: list.accounts, selection: .unknown,
                                             systemDefaultHome: list.systemDefaultHome, rateLimits: list.rateLimits))
        let active: ActiveState?
        let pending: Pending?
        do {
            active = try await vault.activeState(.code)
            pending = try await pendingChange(active)
        } catch {
            log.error("Orca reconcile: the store couldn't be read (\(error)); nothing changed")
            return .readFailed
        }
        switch pending {
        case .push(_, let selection) where !pushPending && list.selection != selection:
            // Left pending for a reconcile that may push; following Orca now would undo the user's newer change.
            return .unchanged
        case .push(let account, let selection):
            return await push(account, selection: selection, list: list, backend: backend, sync: sync)
        case .notPushable:
            // Handing Orca's selection to OrcaSync could make it apply Orca's older selection.
            return .unchanged
        case nil:
            return await followOrca(list, active: active, sync: sync)
        }
    }

    /// Switchboard's change is newer when it wasn't Orca's and the newest successful Code switch went to the active
    /// account natively, so Orca never got it.
    private func pendingChange(_ active: ActiveState?) async throws -> Pending? {
        guard let active, active.changedBy != .orca else { return nil }
        guard let newest = try await vault.newestSucceededSwitch(surface: .code), newest.via == .native,
              newest.toAccountId == active.accountId,
              let account = try await vault.account(id: active.accountId) else { return nil }
        switch account.owner {
        case .system:
            return .push(account, .systemDefault)
        case .orca:
            // Gone from Orca: nothing to push, and Orca's own selection is the one left to follow.
            guard !account.removedInOrca, let orcaId = account.orcaAccountId else { return nil }
            return .push(account, .account(orcaId))
        case .switchboard:
            return .notPushable
        }
    }

    private func push(_ account: Account, selection: OrcaSelection, list: OrcaAccountList, backend: OrcaBackend,
                      sync: OrcaSync) async -> ReconcileResult {
        if list.selection == selection {
            // Orca already has it: logged as delivered, so a later change in Orca isn't overwritten by it.
            await record(via: .orca, from: account.id, toAccount: account.id, failure: nil)
            _ = await sync.apply(list)
            return .unchanged
        }
        do {
            try await backend.select(account)
        } catch {
            await record(via: .orca, from: account.id, toAccount: account.id,
                         failure: .backendFailed(Redaction.redact(String(describing: error))))
            log.error("Orca reconcile: \(account.id) couldn't be selected in Orca; trying again next time")
            return .pushFailed(account.id)
        }
        // Logged, so the same change isn't pushed again.
        await record(via: .orca, from: account.id, toAccount: account.id, failure: nil)
        // OrcaSync's baseline must be the pushed selection, not the list read before the push.
        if let fresh = try? await backend.accountList() { _ = await sync.apply(fresh) }
        return .pushed(account.id)
    }

    /// Orca's selection is the newer one: OrcaSync applies it when it has a baseline, else it is applied here.
    private func followOrca(_ list: OrcaAccountList, active: ActiveState?, sync: OrcaSync) async -> ReconcileResult {
        for change in await sync.apply(list) {
            if case .activeChanged(_, let current) = change {
                publish(await orcaOutcome(current))
                return .appliedOrcaSelection(current)
            }
        }
        guard let target = await orcaTarget(list.selection) else { return .unchanged }
        let current = (try? await vault.activeState(.code)) ?? active
        guard current?.accountId != target.account.id else { return .unchanged }
        do {
            try pointer.write(configDir: target.configDir)
        } catch {
            log.error("Orca reconcile: the pointer couldn't follow Orca's selection (\(error))")
            return .unchanged
        }
        do {
            try await saveActiveState(ActiveState(surface: .code, accountId: target.account.id, since: clock.now(),
                                                  changedBy: .orca))
        } catch {
            await pointBack(to: current)
            log.error("Orca reconcile: Orca's selection couldn't be stored (\(error))")
            return .unchanged
        }
        publish(await orcaOutcome(target.account.id))
        return .appliedOrcaSelection(target.account.id)
    }

    /// The listed account and config dir Orca's selection names; nil when unknown or not a listed account.
    private func orcaTarget(_ selection: OrcaSelection) async -> (account: Account, configDir: URL?)? {
        switch selection {
        case .unknown:
            return nil
        case .systemDefault:
            guard let system = try? await vault.account(id: Account.systemId) else { return nil }
            return (system, nil)
        case .account(let orcaId):
            let accounts = (try? await vault.accounts()) ?? []
            guard let account = accounts.first(where: { $0.owner == .orca && $0.orcaAccountId == orcaId }),
                  let profile = try? await vault.codeProfile(accountId: account.id) else { return nil }
            return (account, URL(fileURLWithPath: profile.configDir))
        }
    }
}

/// The pointer against the stored Code active account, as the repair sees it (contract K1.9, DR2.4).
enum PointerHealth: Sendable, Equatable {
    case follows(String), differs(String), noUsableProfile(String)
    /// The store couldn't be read.
    case unknown
}

// Pointer repair (contract K1.9) and Orca syncs inside the provider's queue (K1.6).
extension CodeProvider {
    /// The pointer follows the stored active state; an account without a usable profile leaves it as it is.
    /// Returns false while a rollback is still owed: the stored state may name a switch that failed, so no step may
    /// write the pointer or the state until the rollback is stored (contract K1.9).
    func repairNow() async -> Bool {
        if let owed = owedRollback {
            do {
                try await saveActiveState(owed)
                owedRollback = nil
                resolvedLogOnce("owed")
            } catch {
                logOnce("owed", "Code pointer: the rolled-back active account still can't be stored (\(error))")
                return false
            }
        }
        guard let state = try? await vault.activeState(.code) else { return true }
        // `.some(nil)` is System default, a target; only nil (or a store error) means no usable profile.
        let found: URL??
        do {
            found = try await pointerTarget(for: state)
        } catch {
            found = nil
        }
        guard let configDir = found else {
            logOnce("repair:\(state.accountId)",
                    "Code pointer: the active account \(state.accountId) has no usable profile; pointer left")
            return true
        }
        if state.accountId != Account.systemId { resolvedLogOnce("repair:\(state.accountId)") }
        guard !pointerMatches(configDir) else { return true }
        do {
            try pointer.write(configDir: configDir)
            resolvedLogOnce("repair-write:\(state.accountId)")
            log.info("Code pointer repaired to follow the active account \(state.accountId)")
            publish(CodeSwitchOutcome(accountId: state.accountId, configDir: configDir, changedBy: state.changedBy,
                                      succeeded: true))
        } catch {
            logOnce("repair-write:\(state.accountId)",
                    "Code pointer: couldn't follow the active account (\(error)); trying again next step")
        }
        return true
    }

    /// The Orca backend when Orca runs and *Use Orca when available* is on, after a fresh check.
    func runningOrca() async -> OrcaBackend? {
        let useOrca = (try? await vault.settings().useOrca) ?? AppSettings().useOrca
        guard let system = try? await vault.account(id: Account.systemId) else { return nil }
        return await resolver.backend(for: system, useOrca: useOrca) as? OrcaBackend
    }

    /// What observers are told about an Orca selection now driving the pointer.
    func orcaOutcome(_ accountId: String) async -> CodeSwitchOutcome {
        var configDir: URL?
        if accountId != Account.systemId, let profile = try? await vault.codeProfile(accountId: accountId) {
            configDir = URL(fileURLWithPath: profile.configDir)
        }
        return CodeSwitchOutcome(accountId: accountId, configDir: configDir, changedBy: .orca, succeeded: true)
    }

    /// The pointer target K1.9 wants for `state`: `.some(nil)` is System default, nil an account without a usable
    /// profile.
    /// A store that can't be read throws.
    func pointerTarget(for state: ActiveState) async throws -> URL?? {
        guard state.accountId != Account.systemId else { return .some(nil) }
        guard let account = try await vault.account(id: state.accountId), !account.removedInOrca,
              let profile = try await vault.codeProfile(accountId: account.id), Self.isFolder(profile.configDir)
        else { return nil }
        return .some(URL(fileURLWithPath: profile.configDir))
    }

    /// Whether the pointer names `configDir` (nil: System default) as K1.9 compares it: the path as written.
    func pointerMatches(_ configDir: URL?) -> Bool {
        let wanted = configDir?.standardizedFileURL.path ?? ""
        let current: String? = switch pointer.read() {
        case .systemDefault: ""
        case .profile(let url): url.path
        case .invalid: nil
        }
        return current == wanted
    }

    /// What the repair would find now, without writing (contract DR2.4).
    func pointerHealth() async -> PointerHealth {
        if let owed = owedRollback { return .differs(owed.accountId) }
        let stored: ActiveState?
        do {
            stored = try await vault.activeState(.code)
        } catch {
            return .unknown
        }
        guard let state = stored else { return .follows(Account.systemId) }
        let found: URL??
        do {
            found = try await pointerTarget(for: state)
        } catch {
            return .unknown
        }
        guard let target = found else { return .noUsableProfile(state.accountId) }
        return pointerMatches(target) ? .follows(state.accountId) : .differs(state.accountId)
    }

    static func isFolder(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }
}
