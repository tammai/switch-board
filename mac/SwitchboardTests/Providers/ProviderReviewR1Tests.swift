import Foundation
import LocalAuthentication
import Security
import Testing
@testable import SwitchboardShared

/// Reconcile on every path, pointer repair, ordered outcomes, store read errors and the Keychain query's limits.
@Suite(.timeLimit(.minutes(1))) struct ProviderReviewR1Tests {
    static let idA = ProviderHarness.idA
    static let idB = ProviderHarness.idB

    func startOrca(_ harness: ProviderHarness, selecting orcaId: String?, accounts: [String] = [idA, idB]) throws {
        try harness.orca?.answer("status", fixture: "status.json")
        try harness.orca?.answer("account-list", harness.orcaListData(selecting: orcaId, accounts: accounts))
    }

    // MARK: K3-PEND

    @Test func aPendingSwitchOrcaAlreadyHasCountsAsDeliveredSoALaterOrcaChangeWins() async throws {
        let harness = try ProviderHarness(orcaInstalled: true)
        try await harness.listOrcaAccounts(selecting: nil)
        let idA = try await harness.accountId(orcaId: Self.idA)
        let idB = try await harness.accountId(orcaId: Self.idB)
        harness.clock.advance(by: 1)
        try await harness.provider.switchTo(accountId: idA, origin: .switchboard)
        try startOrca(harness, selecting: Self.idA)
        harness.clock.advance(by: 1)
        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .unchanged)

        // Switchboard quits, the user picks B in Orca, Switchboard starts again with a fresh OrcaSync.
        let fresh = OrcaSync(vault: harness.vault, pointer: harness.pointer, clock: harness.clock,
                             log: harness.logs.log)
        try harness.orca?.answer("account-list", harness.orcaListData(selecting: Self.idB))
        harness.clock.advance(by: 1)
        #expect(await harness.provider.reconcileWithOrca(sync: fresh) == .appliedOrcaSelection(idB))
        #expect(harness.orcaSelects.isEmpty)
        #expect(harness.pointerPath == harness.orcaHome(Self.idB).path)
    }

    // MARK: K3-LIST

    @Test func anAccountRemovedInOrcaIsNotPushedAndIsHidden() async throws {
        let harness = try ProviderHarness(orcaInstalled: true)
        try await harness.listOrcaAccounts(selecting: nil)
        let idA = try await harness.accountId(orcaId: Self.idA)
        harness.clock.advance(by: 1)
        try await harness.provider.switchTo(accountId: idA, origin: .switchboard)
        try startOrca(harness, selecting: nil, accounts: [Self.idB])
        harness.clock.advance(by: 1)

        // The active account is gone from Orca, so Orca's selection (System default) is followed (R2-HIDDEN-ACTIVE).
        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .appliedOrcaSelection(Account.systemId))
        #expect(harness.orcaSelects.isEmpty)
        #expect(try await harness.vault.account(id: idA)?.removedInOrca == true)
        #expect(harness.pointerPath == "")
    }

    @Test func accountsAddedInOrcaAreListedWhenAPushRuns() async throws {
        let harness = try ProviderHarness(orcaInstalled: true)
        for id in [Self.idA, Self.idB] {
            try FileManager.default.createDirectory(at: harness.orcaHome(id), withIntermediateDirectories: true)
        }
        _ = await harness.sync.apply(try OrcaAccountList.parse(
            harness.orcaListData(selecting: nil, accounts: [Self.idB])))
        let idB = try await harness.accountId(orcaId: Self.idB)
        harness.clock.advance(by: 1)
        try await harness.provider.switchTo(accountId: idB, origin: .switchboard)
        try startOrca(harness, selecting: nil)
        harness.clock.advance(by: 1)

        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .pushed(idB))
        #expect(try await harness.vault.accounts().contains { $0.orcaAccountId == Self.idA })
    }

    @Test func aFailedPushStillListsOrcasAccounts() async throws {
        let harness = try ProviderHarness(orcaInstalled: true)
        _ = await harness.sync.apply(try OrcaAccountList.parse(
            harness.orcaListData(selecting: nil, accounts: [Self.idB])))
        for id in [Self.idA, Self.idB] {
            try FileManager.default.createDirectory(at: harness.orcaHome(id), withIntermediateDirectories: true)
        }
        try await harness.provider.switchTo(accountId: Account.systemId, origin: .switchboard)
        try startOrca(harness, selecting: Self.idB)
        try harness.orca?.answer("account-select", OrcaFixtures.data("error.invalid-argument.json"), exit: 1)
        harness.clock.advance(by: 1)

        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .pushFailed(Account.systemId))
        #expect(try await harness.vault.accounts().contains { $0.orcaAccountId == Self.idA })
        #expect(try await harness.vault.activeState(.code)?.accountId == Account.systemId)
    }

    // MARK: K1.4-RACE and STATE-SPLIT

    @Test func anOrcaSyncReadDuringASelectWhosePointerFailsLeavesNothingDisagreeing() async throws {
        let harness = try ProviderHarness(orcaRunning: true)
        try await harness.listOrcaAccounts(selecting: nil)
        let idA = try await harness.accountId(orcaId: Self.idA)
        let selected = try OrcaAccountList.parse(harness.orcaListData(selecting: Self.idA))
        defer { harness.runner.afterSelect.mutate { $0 = nil } }
        harness.runner.afterSelect.mutate { hook in
            hook = { _ = await harness.sync.apply(selected) }
        }
        let folder = harness.home.root.switchboardDir
        try Data().write(to: folder)

        await #expect(throws: CodeSwitchError.pointerFailed) {
            try await harness.provider.switchTo(accountId: idA, origin: .switchboard)
        }
        try FileManager.default.removeItem(at: folder)
        harness.runner.afterSelect.mutate { $0 = nil }
        try harness.orca?.answer("account-list", harness.orcaListData(selecting: Self.idA))
        _ = await harness.provider.syncOrca(sync: harness.sync)

        #expect(try await harness.vault.activeState(.code)?.accountId == idA)
        #expect(harness.pointerPath == harness.orcaHome(Self.idA).path)
    }

    @Test func aPointerThatDisagreesWithTheStoredStateIsRepaired() async throws {
        let harness = try ProviderHarness()
        let dirA = try await harness.addSwitchboardAccount("acct-a")
        let dirB = try await harness.addSwitchboardAccount("acct-b")
        try await harness.vault.save(ActiveState(surface: .code, accountId: "acct-b", since: harness.clock.now(),
                                                 changedBy: .switchboard))
        try harness.pointer.write(configDir: dirA)

        await harness.provider.repairPointer()
        #expect(harness.pointerPath == dirB.path)

        try Data("relative/path".utf8).write(to: harness.home.root.pointerFile)
        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .orcaNotRunning)
        #expect(harness.pointerPath == dirB.path)
    }

    @Test func aStateWhoseAccountHasNoUsableProfileLeavesThePointer() async throws {
        let harness = try ProviderHarness()
        let dirA = try await harness.addSwitchboardAccount("acct-a")
        let dirB = try await harness.addSwitchboardAccount("acct-b")
        try FileManager.default.removeItem(at: dirB)
        try await harness.vault.save(ActiveState(surface: .code, accountId: "acct-b", since: harness.clock.now(),
                                                 changedBy: .switchboard))
        try harness.pointer.write(configDir: dirA)
        await harness.provider.repairPointer()
        #expect(harness.pointerPath == dirA.path)
    }

    @Test func aDisagreeingPointerIsRepairedByTheNextQueuedStep() async throws {
        let harness = try ProviderHarness()
        let dirA = try await harness.addSwitchboardAccount("acct-a")
        try await harness.provider.switchTo(accountId: "acct-a", origin: .switchboard)
        try harness.pointer.write(configDir: URL(fileURLWithPath: "/somewhere/else"))
        _ = try? await harness.provider.switchTo(accountId: "nobody", origin: .switchboard)
        #expect(harness.pointerPath == dirA.path)
    }

    // MARK: NOTIFY-ORDER

    @Test func outcomesArriveInTheOrderTheSwitchesRan() async throws {
        let harness = try ProviderHarness()
        try await harness.addSwitchboardAccount("acct-a")
        try await harness.addSwitchboardAccount("acct-b")
        let stream = await harness.provider.outcomes()
        let reader = Task {
            var seen: [String] = []
            for await outcome in stream {
                if outcome.accountId == "acct-a" { try? await Task.sleep(for: .milliseconds(200)) }
                seen.append(outcome.accountId)
                if seen.count == 6 { break }
            }
            return seen
        }
        await withTaskGroup(of: Void.self) { group in
            for id in ["acct-a", "acct-b", "acct-a", "acct-b", "acct-a", "acct-b"] {
                group.addTask { _ = try? await harness.provider.switchTo(accountId: id, origin: .switchboard) }
            }
        }
        let logged = try await harness.codeEvents().map(\.toAccountId)
        #expect(await reader.value == logged)
    }

    // MARK: PRECHECK-ERR

    func fileHarness() throws -> (ProviderHarness, String) {
        let home = try TempHome()
        try FileManager.default.createDirectory(at: home.root.appSupportDir, withIntermediateDirectories: true)
        let harness = try ProviderHarness(vault: try Vault(databaseURL: home.root.databaseFile), home: home)
        return (harness, home.root.databaseFile.path)
    }

    @Test func aProfileThatCantBeReadIsAStoreFailureNotNoProfile() async throws {
        let (harness, path) = try fileHarness()
        try await harness.addSwitchboardAccount("acct-a")
        try SQLiteTestDB.exec(path, "PRAGMA foreign_keys = OFF; DROP TABLE code_profile;")
        await #expect(throws: CodeSwitchError.storeFailed) {
            try await harness.provider.switchTo(accountId: "acct-a", origin: .switchboard)
        }
    }

    @Test func anActiveStateThatCantBeReadIsRefusedBeforeAnythingRuns() async throws {
        let (harness, path) = try fileHarness()
        try await harness.addSwitchboardAccount("acct-a")
        try SQLiteTestDB.exec(path, "DROP TABLE active_state;")
        await #expect(throws: CodeSwitchError.storeFailed) {
            try await harness.provider.switchTo(accountId: "acct-a", origin: .switchboard)
        }
        #expect(!FileManager.default.fileExists(atPath: harness.home.root.pointerFile.path))
        #expect(try await harness.codeEvents().isEmpty)
    }

    // MARK: Orca syncs share the queue

    @Test func anOrcaSyncThroughTheProviderTellsObserversAndWaitsForASwitch() async throws {
        let harness = try ProviderHarness(orcaRunning: true)
        try await harness.listOrcaAccounts(selecting: nil)
        let idB = try await harness.accountId(orcaId: Self.idB)
        try harness.orca?.answer("account-list", harness.orcaListData(selecting: Self.idB))
        let stream = await harness.provider.outcomes()

        let changes = await harness.provider.syncOrca(sync: harness.sync)

        #expect(changes.contains(.activeChanged(previous: nil, current: idB)))
        var iterator = stream.makeAsyncIterator()
        #expect(await iterator.next()?.accountId == idB)
    }

    @Test func anOrcaSyncWithOrcaNotRunningReadsNothing() async throws {
        let harness = try ProviderHarness(orcaInstalled: true)
        #expect(await harness.provider.syncOrca(sync: harness.sync).isEmpty)
        #expect(!(harness.orca?.calls.contains("account list --json") ?? true))
    }

    // MARK: SEC-001, SEC-003

    @Test func theExistenceQueryForbidsUserInteraction() {
        let query = SystemKeychainClient.existenceQuery(service: "Claude Code-credentials-abcd1234", account: "me")
        let context = query[kSecUseAuthenticationContext as String] as? LAContext
        #expect(context?.interactionNotAllowed == true)
    }

    @Test func anAccountWithNeitherAccountUuidNorEmailIsNeverOk() async throws {
        let harness = try ProviderHarness()
        let dir = try ProfileSharing(root: harness.home.root).createHome(accountId: "acct-bare")
        try harness.signIn(dir, accountUuid: "u1", email: "x@example.com")
        let now = harness.clock.now()
        let bare = Account(id: "acct-bare", label: "Bare", color: nil, email: nil, accountUuid: nil, orgUuid: nil,
                           orgName: nil, plan: nil, owner: .orca, orcaAccountId: nil, removedInOrca: false,
                           createdAt: now, updatedAt: now, orcaSyncedAt: nil)
        #expect(try await harness.profiles.status(of: bare, configDir: dir) == .needsSignIn)
    }
}
