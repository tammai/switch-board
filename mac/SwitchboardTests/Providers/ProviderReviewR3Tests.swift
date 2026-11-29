import Foundation
import Testing
@testable import SwitchboardShared

/// While a rollback is owed, no step writes anything.
@Suite(.timeLimit(.minutes(1))) struct ProviderReviewR3Tests {
    static let idA = ProviderHarness.idA
    static let idB = ProviderHarness.idB

    /// Orca running, `acct-own` active; a select of Orca account A failed and so did its rollback; saves still fail.
    func owingARollback() async throws -> (ProviderHarness, URL) {
        let harness = try ProviderHarness(orcaRunning: true)
        let own = try await harness.addSwitchboardAccount("acct-own")
        try await harness.addSwitchboardAccount("acct-other")
        try await harness.provider.switchTo(accountId: "acct-own", origin: .switchboard)
        try await harness.listOrcaAccounts(selecting: nil)
        let idA = try await harness.accountId(orcaId: Self.idA)
        try harness.orca?.answer("account-select", OrcaFixtures.data("error.invalid-argument.json"), exit: 1)
        harness.runner.afterSelect.mutate { hook in
            hook = { await harness.provider.failActiveStateSavesForTesting(true) }
        }
        harness.clock.advance(by: 1)
        await #expect(throws: CodeSwitchError.self) {
            try await harness.provider.switchTo(accountId: idA, origin: .switchboard)
        }
        harness.runner.afterSelect.mutate { $0 = nil }
        return (harness, own)
    }

    @Test func aNativeSwitchWhileARollbackIsOwedIsRefusedAndMovesNothing() async throws {
        let (harness, own) = try await owingARollback()
        let eventsBefore = try await harness.codeEvents().count
        await #expect(throws: CodeSwitchError.storeFailed) {
            try await harness.provider.switchTo(accountId: "acct-other", origin: .switchboard)
        }
        #expect(harness.pointerPath == own.path)
        #expect(try await harness.codeEvents().count == eventsBefore)
    }

    @Test func aReconcileWhileARollbackIsOwedChangesNothing() async throws {
        let (harness, own) = try await owingARollback()
        try harness.orca?.answer("account-list", harness.orcaListData(selecting: Self.idB))
        let callsBefore = harness.orca?.calls.count
        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .readFailed)
        #expect(harness.pointerPath == own.path)
        #expect(harness.orca?.calls.count == callsBefore)
    }

    @Test func anOrcaSyncWhileARollbackIsOwedAppliesNothingAndIsAppliedLater() async throws {
        let (harness, own) = try await owingARollback()
        try harness.orca?.answer("account-list", harness.orcaListData(selecting: Self.idB))
        #expect(await harness.provider.syncOrca(sync: harness.sync).isEmpty)
        #expect(harness.pointerPath == own.path)

        await harness.provider.failActiveStateSavesForTesting(false)
        let idB = try await harness.accountId(orcaId: Self.idB)
        let changes = await harness.provider.syncOrca(sync: harness.sync)
        #expect(changes.contains(.activeChanged(previous: "acct-own", current: idB)))
        #expect(harness.pointerPath == harness.orcaHome(Self.idB).path)
    }

    @Test func onceTheRollbackIsStoredSwitchesRunAgain() async throws {
        let (harness, _) = try await owingARollback()
        await harness.provider.failActiveStateSavesForTesting(false)
        let other = try await harness.provider.switchTo(accountId: "acct-other", origin: .switchboard)
        #expect(other.fromAccountId == "acct-own")
        #expect(other.result == .succeeded)
    }

    @Test func aRepairFailureThatComesBackIsLoggedAgain() async throws {
        let harness = try ProviderHarness()
        try await harness.addSwitchboardAccount("acct-a")
        try await harness.provider.switchTo(accountId: "acct-a", origin: .switchboard)
        let folder = harness.home.root.switchboardDir
        for _ in 0..<2 {
            try FileManager.default.removeItem(at: folder)
            try Data().write(to: folder)
            await harness.provider.repairPointer()
            await harness.provider.repairPointer()
            try FileManager.default.removeItem(at: folder)
            await harness.provider.repairPointer()
        }
        #expect(harness.logs.lines.filter { $0.contains("couldn't follow the active account") }.count == 2)
    }

    @Test func aRollbackThatKeepsFailingIsLoggedOnce() async throws {
        let (harness, _) = try await owingARollback()
        for _ in 0..<3 { _ = await harness.provider.syncOrca(sync: harness.sync) }
        let lines = harness.logs.lines.filter { $0.contains("rolled-back") }
        #expect(lines.count == 1)
    }
}
