import Foundation
import Testing
@testable import SwitchboardShared

/// The repair never follows a failed switch, tells observers, and a removed active account follows Orca.
@Suite(.timeLimit(.minutes(1))) struct ProviderReviewR2Tests {
    static let idA = ProviderHarness.idA
    static let idB = ProviderHarness.idB

    /// Orca running, `acct-own` active and pointed at; a select of Orca account A fails and so does the rollback save.
    func failedSelectWithFailedRollback() async throws -> (ProviderHarness, URL) {
        let harness = try ProviderHarness(orcaRunning: true)
        let own = try await harness.addSwitchboardAccount("acct-own")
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

    @Test func aRollbackThatCouldNotBeStoredIsNotRepairedTowardTheTarget() async throws {
        let (harness, own) = try await failedSelectWithFailedRollback()
        #expect(harness.pointerPath == own.path)

        _ = try? await harness.provider.switchTo(accountId: "nobody", origin: .switchboard)
        #expect(harness.pointerPath == own.path)

        await harness.provider.failActiveStateSavesForTesting(false)
        await harness.provider.repairPointer()
        #expect(harness.pointerPath == own.path)
        #expect(try await harness.vault.activeState(.code)?.accountId == "acct-own")
    }

    @Test func aRepairThatMovesThePointerTellsObservers() async throws {
        let harness = try ProviderHarness()
        let dirA = try await harness.addSwitchboardAccount("acct-a")
        try await harness.provider.switchTo(accountId: "acct-a", origin: .widget)
        try harness.pointer.write(configDir: nil)
        let stream = await harness.provider.outcomes()

        await harness.provider.repairPointer()

        var iterator = stream.makeAsyncIterator()
        let expected = CodeSwitchOutcome(accountId: "acct-a", configDir: URL(fileURLWithPath: dirA.path),
                                         changedBy: .widget, succeeded: true)
        #expect(await iterator.next() == expected)
    }

    @Test func anActiveAccountRemovedInOrcaFollowsOrcasSelection() async throws {
        let harness = try ProviderHarness(orcaInstalled: true)
        try await harness.listOrcaAccounts(selecting: nil)
        let idA = try await harness.accountId(orcaId: Self.idA)
        let idB = try await harness.accountId(orcaId: Self.idB)
        harness.clock.advance(by: 1)
        try await harness.provider.switchTo(accountId: idA, origin: .switchboard)
        try harness.orca?.answer("status", fixture: "status.json")
        try harness.orca?.answer("account-list", harness.orcaListData(selecting: Self.idB, accounts: [Self.idB]))
        harness.clock.advance(by: 1)

        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .appliedOrcaSelection(idB))
        #expect(harness.orcaSelects.isEmpty)
        #expect(harness.pointerPath == harness.orcaHome(Self.idB).path)
    }
}
