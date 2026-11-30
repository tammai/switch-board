import Foundation

/// Why a Claude Desktop operation was refused or failed (contract D3).
enum DesktopError: Error, Equatable, Sendable {
    /// Another Desktop operation is running.
    case busy
    /// An earlier operation was interrupted and isn't undone yet (its journal remains); nothing runs until it is.
    case unfinishedOperation
    /// The account id isn't a plain name, so no path is built from it.
    case invalidAccount
    case unknownAccount
    /// The account has no usable saved Desktop login.
    case noSnapshot
    /// Claude runs and the caller hasn't confirmed quitting it.
    case needsConfirmation
    /// Claude didn't exit within 30 s of the quit request; nothing was written.
    case quitTimedOut
    /// Claude was running again just before the first write; nothing was written.
    case claudeRunning
    /// Claude's files (or a snapshot) aren't in a known shape; nothing was written. The text names what.
    case needsUpdate(String)
    /// Desktop holds a login no saved account owns.
    case currentLoginNotSaved
    /// Desktop holds no login to save.
    case noLogin
    /// The login copied in didn't read back as saved; the previous login was put back.
    case verifyFailed
    /// A file operation failed; the text names the item or path, never content.
    case ioFailure(String)
    /// Switchboard's store couldn't be written; the previous login was put back.
    case storeFailed
    /// Putting the previous login back failed too; it is kept in this Desktop backup.
    case restoreFailed(backupID: String)
    /// The switch is done, but its journal couldn't be removed, so the next launch puts the previous login back.
    case journalNotRemoved
}

/// A step of a Desktop swap, reported after it completes (contract D3.2, D4).
enum DesktopSwapStep: Equatable, Sendable {
    case journalWritten
    case itemMoved(String)
    case itemCopied(String)
    case activeSaved
    /// The outgoing account's snapshot was moved to its previous copy; the new one isn't in place yet.
    case outgoingMovedAside
    case outgoingSaved
    case journalRemoved
}

/// What launch recovery did (contract D4.2).
enum DesktopRecovery: Equatable, Sendable {
    /// No journal: nothing was interrupted.
    case nothing
    /// The login from before the interrupted operation is back in place.
    case restored
    /// Claude runs, so nothing was written; the journal waits for the next launch.
    case waitingForClaude
    /// The journal or its backup couldn't be read; left in place.
    case unreadable
    /// A Desktop operation is running; nothing was touched.
    case busy
}

/// The one place Claude Desktop's login is switched, saved or cleared (SPEC §4b, contract D3).
actor DesktopProvider {
    static let quitWaitSeconds = 30.0

    let vault: Vault
    let app: any DesktopAppControlling
    let clock: any WallClock
    let log: AppLog
    let files: DesktopLoginFiles
    /// Test seam: runs after each swap step; a throw there is a failure at that step.
    private var onStep: (@Sendable (DesktopSwapStep) throws -> Void)?
    /// Set before an operation's first `await`, so a second one arriving at any suspension point is refused.
    private var busy = false
    /// Claude was opened during the running operation, so a failure doesn't open it twice.
    private var opened = false

    init(root: FileSystemRoot, vault: Vault, app: any DesktopAppControlling, clock: any WallClock,
         log: AppLog = AppLog(category: "desktop")) {
        self.vault = vault
        self.app = app
        self.clock = clock
        self.log = log
        files = DesktopLoginFiles(root: root, clock: clock)
    }

    func setOnStep(_ hook: (@Sendable (DesktopSwapStep) throws -> Void)?) {
        onStep = hook
    }

    /// Switches Claude Desktop to `accountId`'s saved login (D3.2); with `keepingUnsaved`, a live login no saved
    /// account owns goes into the switch's backup instead of refusing the switch.
    func switchTo(accountId: String, confirmed: Bool, origin: ChangedBy, keepingUnsaved: Bool = false) async throws {
        try begin()
        defer { busy = false }
        try await requireAccount(accountId)
        guard let login = try await store({ try await self.vault.desktopLogin(accountId: accountId) }),
              login.status == .ready else { throw DesktopError.noSnapshot }
        let active = try await store { try await self.vault.activeState(.desktop)?.accountId }
        if active == accountId { return }
        try await checkSwitch(to: login, active: active, keepingUnsaved: keepingUnsaved)
        let wasRunning = try await quitIfRunning(confirmed: confirmed)
        let journalCleared: Bool
        do {
            // Claude may write its files as it quits, so every rule is checked again before the first write.
            try await checkSwitch(to: login, active: active, keepingUnsaved: keepingUnsaved)
            journalCleared = try await swap(from: active, to: accountId, origin: origin)
        } catch {
            await reopenAfterFailure(wasRunning: wasRunning, error)
            throw error
        }
        await record(from: active, to: accountId, result: .succeeded, error: nil)
        log.info("desktop: switched from \(active ?? "none") to \(accountId)")
        await openClaude()
        if !journalCleared { throw DesktopError.journalNotRemoved }
    }

    /// Saves the login Desktop holds now as `accountId`'s, keeping the snapshot it replaces in a backup (D3.4).
    func saveCurrentLogin(as accountId: String, confirmed: Bool) async throws {
        try begin()
        defer { busy = false }
        try await requireAccount(accountId)
        let preflight = { [files] in
            try files.checkShape(of: files.dataDir, named: "Claude's data folder")
            guard files.hasLogin(in: files.dataDir) else { throw DesktopError.noLogin }
        }
        try preflight()
        let wasRunning = try await quitIfRunning(confirmed: confirmed)
        do {
            try preflight()
            guard await !app.isRunning() else { throw DesktopError.claudeRunning }
            try files.replaceSnapshot(accountId, from: files.dataDir)
            let now = clock.now()
            let folder = try files.snapshotFolder(accountId).path
            try await store {
                try await self.vault.save(DesktopLogin(accountId: accountId, snapshotPath: folder, status: .ready,
                                                       lastVerifiedAt: now))
                try await self.vault.save(ActiveState(surface: .desktop, accountId: accountId, since: now,
                                                      changedBy: .switchboard))
            }
        } catch {
            await reopenAfterFailure(wasRunning: wasRunning, error)
            throw error
        }
        log.info("desktop: saved the current login as \(accountId)")
        if wasRunning { await openClaude() }
    }

    /// Saves the current login and opens Claude signed out (D3.5).
    func signInAnother(confirmed: Bool) async throws {
        try begin()
        defer { busy = false }
        let active = try await store { try await self.vault.activeState(.desktop)?.accountId }
        let preflight = { [files] in
            try files.checkShape(of: files.dataDir, named: "Claude's data folder")
            if active == nil, files.hasLogin(in: files.dataDir) { throw DesktopError.currentLoginNotSaved }
        }
        try preflight()
        let wasRunning = try await quitIfRunning(confirmed: confirmed)
        let journalCleared: Bool
        do {
            try preflight()
            journalCleared = try await swap(from: active, to: nil, origin: .switchboard)
        } catch {
            await reopenAfterFailure(wasRunning: wasRunning, error)
            throw error
        }
        log.info("desktop: cleared the login of \(active ?? "none") for a new sign-in")
        await openClaude()
        if !journalCleared { throw DesktopError.journalNotRemoved }
    }

    // MARK: Steps

    private func begin() throws {
        guard !busy else { throw DesktopError.busy }
        guard !files.hasJournal else { throw DesktopError.unfinishedOperation }
        busy = true
        opened = false
    }

    private func requireAccount(_ accountId: String) async throws {
        guard DesktopLoginFiles.isPlainName(accountId) else { throw DesktopError.invalidAccount }
        guard try await store({ try await self.vault.account(id: accountId) }) != nil else {
            throw DesktopError.unknownAccount
        }
    }

    /// A switch's checks (D3.2); a target snapshot in an unknown shape marks its login `needs_update` (D2.2).
    private func checkSwitch(to login: DesktopLogin, active: String?, keepingUnsaved: Bool) async throws {
        try files.checkShape(of: files.dataDir, named: "Claude's data folder")
        do {
            try files.checkShape(of: try files.snapshotFolder(login.accountId), named: "the saved login")
        } catch {
            var marked = login
            marked.status = .needsUpdate
            try? await vault.save(marked)
            log.error("desktop: the saved login of \(login.accountId) isn't in a known shape")
            throw error
        }
        if active == nil, !keepingUnsaved, files.hasLogin(in: files.dataDir) {
            throw DesktopError.currentLoginNotSaved
        }
    }

    /// D3.1: true when Claude ran and has now quit.
    private func quitIfRunning(confirmed: Bool) async throws -> Bool {
        guard await app.isRunning() else { return false }
        guard confirmed else { throw DesktopError.needsConfirmation }
        _ = await app.requestQuit()
        let deadline = clock.now().addingTimeInterval(Self.quitWaitSeconds)
        while await app.isRunning() {
            guard clock.now() < deadline else { throw DesktopError.quitTimedOut }
            do {
                try await clock.sleep(seconds: 0.5)
            } catch {
                throw DesktopError.quitTimedOut
            }
        }
        return true
    }

    /// D3.2/D3.5 from the backup on: moves the live login out, copies `target`'s in (nil: none), stores the active
    /// account, then saves the moved items as `from`'s (D2.4). Returns whether the journal was removed.
    private func swap(from: String?, to target: String?, origin: ChangedBy) async throws -> Bool {
        guard await !app.isRunning() else { throw DesktopError.claudeRunning }
        let backup = try files.createBackup()
        let journal = DesktopJournal(backupId: backup.id, activeAccountId: from, targetAccountId: target)
        do {
            try files.writeJournal(journal)
        } catch {
            try? FileManager.default.removeItem(at: backup.folder)
            throw error
        }
        var progress = SwapProgress()
        do {
            try step(.journalWritten)
            try files.moveIntoBackup(backup) { name in
                progress.moved.append(name)
                try step(.itemMoved(name))
            }
            if let target {
                let snapshot = try files.snapshotFolder(target)
                try files.copyItems(from: snapshot, into: files.dataDir) { try step(.itemCopied($0)) }
                guard files.sameItems(files.dataDir, snapshot) else { throw DesktopError.verifyFailed }
            }
            try await setActive(target, changedBy: origin)
            progress.activeChanged = true
            try step(.activeSaved)
            // Last, so a failure before it never touches the outgoing snapshot. With no login items live there is
            // nothing to save, and the outgoing account keeps its saved one.
            if let from, !progress.moved.isEmpty {
                try files.saveOutgoing(from, in: backup) { try step(.outgoingMovedAside) }
                try step(.outgoingSaved)
            }
        } catch {
            try await rollback(backup, journal: journal, progress: progress, cause: error)
        }
        var cleared = true
        do {
            try files.removeJournal()
        } catch {
            log.error("desktop: the operation finished but its journal couldn't be removed")
            cleared = false
        }
        try? step(.journalRemoved)
        if cleared { files.finishOutgoing(in: backup) }
        files.pruneBackups()
        return cleared
    }

    /// How far a swap got before it failed.
    private struct SwapProgress {
        var moved: [String] = []
        var activeChanged = false
    }

    /// D3.3: puts the previous login back and throws what the user is told.
    private func rollback(_ backup: DesktopBackup, journal: DesktopJournal, progress: SwapProgress,
                          cause: any Error) async throws -> Never {
        let from = journal.activeAccountId
        let target = journal.targetAccountId
        let reason = (cause as? DesktopError) ?? .ioFailure("a step failed")
        log.error("desktop: \(target.map { "switch to \($0)" } ?? "sign-in reset") failed (\(reason)); putting back")
        do {
            // The live login goes back even when the snapshot undo fails; the kept journal lets the next launch
            // finish that undo.
            var undoFailure: (any Error)?
            do { try files.undoOutgoing(in: backup, of: from) } catch { undoFailure = error }
            try files.putBack(backup, moved: progress.moved)
            if progress.activeChanged { try await setActive(from, changedBy: .switchboard) }
            if let undoFailure { throw undoFailure }
            try files.removeJournal()
        } catch {
            log.error("desktop: the previous login couldn't be put back (\(error)); backup \(backup.id) kept")
            if let target { await record(from: from, to: target, result: .failed, error: "restore failed") }
            throw DesktopError.restoreFailed(backupID: backup.id)
        }
        if let target { await record(from: from, to: target, result: .restored, error: "\(reason)") }
        await openClaude()
        throw reason
    }

    private func step(_ step: DesktopSwapStep) throws {
        try onStep?(step)
    }

    /// CR-013: Claude quit for the operation comes back after a failure, unless the folder is half restored.
    private func reopenAfterFailure(wasRunning: Bool, _ error: any Error) async {
        if case DesktopError.restoreFailed = error { return }
        if wasRunning, !opened { await openClaude() }
    }

    private func openClaude() async {
        opened = true
        _ = await app.open()
    }
}

extension DesktopProvider {
    /// Finishes an operation a previous run left half done (D4.2).
    func recoverInterruptedOperation() async -> DesktopRecovery {
        guard !busy else { return .busy }
        busy = true
        defer { busy = false }
        guard files.hasJournal else {
            files.sweepOutgoingLeftovers()
            return .nothing
        }
        guard let journal = files.readJournal(), let backup = files.backup(id: journal.backupId) else {
            log.error("desktop: an interrupted operation's journal or backup can't be read; left in place")
            return .unreadable
        }
        if await app.isRunning() {
            log.info("desktop: an interrupted operation waits for Claude to quit")
            return .waitingForClaude
        }
        do {
            try files.checkShape(of: files.dataDir, named: "Claude's data folder")
            try files.checkShape(of: backup.folder, named: "the Desktop backup")
            files.sweepTempCopies(in: files.dataDir)
            try files.undoOutgoing(in: backup, of: journal.activeAccountId)
            try files.putBack(backup, moved: try files.movedItems(in: backup))
            try await setActive(journal.activeAccountId, changedBy: .switchboard)
            try files.removeJournal()
        } catch {
            log.error("desktop: an interrupted operation couldn't be undone (\(error)); backup \(backup.id) kept")
            return .unreadable
        }
        if let target = journal.targetAccountId {
            await record(from: journal.activeAccountId, to: target, result: .restored, error: "interrupted")
        }
        log.info("desktop: put back the login from before an interrupted operation (backup \(backup.id))")
        return .restored
    }

    private func setActive(_ accountId: String?, changedBy: ChangedBy) async throws {
        let now = clock.now()
        try await store {
            if let accountId {
                try await self.vault.save(ActiveState(surface: .desktop, accountId: accountId, since: now,
                                                      changedBy: changedBy))
            } else {
                try await self.vault.clearActiveState(.desktop)
            }
        }
    }

    private func record(from: String?, to target: String, result: SwitchResult, error: String?) async {
        let event = SwitchEvent(id: UUID().uuidString, occurredAt: clock.now(), surface: .desktop, via: .native,
                                fromAccountId: from, toAccountId: target, result: result, restarted: 0, keptRunning: 0,
                                error: error)
        do {
            try await vault.append(event)
        } catch {
            log.error("desktop: the switch couldn't be recorded in Activity")
        }
    }

    private func store<T: Sendable>(_ body: @Sendable () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch {
            log.error("desktop: the store failed (\(error))")
            throw DesktopError.storeFailed
        }
    }
}
