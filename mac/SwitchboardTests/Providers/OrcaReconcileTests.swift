import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct OrcaReconcileTests {
    static let idA = ProviderHarness.idA
    static let idB = ProviderHarness.idB

    /// Orca installed but not running, its accounts listed with `selecting` as Orca's selection.
    func notRunning(selecting orcaId: String? = nil) async throws -> ProviderHarness {
        let harness = try ProviderHarness(orcaInstalled: true)
        try await harness.listOrcaAccounts(selecting: orcaId)
        return harness
    }

    func startOrca(_ harness: ProviderHarness, selecting orcaId: String?) throws {
        try harness.orca?.answer("status", fixture: "status.json")
        try harness.orca?.answer("account-list", harness.orcaListData(selecting: orcaId))
    }

    @Test func aNativeSwitchToAnOrcaAccountIsPushedOnceWhenOrcaStarts() async throws {
        let harness = try await notRunning()
        let id = try await harness.accountId(orcaId: Self.idA)
        harness.clock.advance(by: 1)
        try await harness.provider.switchTo(accountId: id, origin: .switchboard)
        try startOrca(harness, selecting: nil)
        harness.clock.advance(by: 1)

        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .pushed(id))
        #expect(harness.orcaSelects == [Self.idA])
        let push = try #require(try await harness.codeEvents().last)
        #expect(push.via == .orca)
        #expect(push.result == .succeeded)
        #expect(push.fromAccountId == id)
        #expect(push.toAccountId == id)

        try harness.orca?.answer("account-list", harness.orcaListData(selecting: Self.idA))
        harness.clock.advance(by: 1)
        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .unchanged)
        #expect(harness.orcaSelects == [Self.idA])
        let changes = await harness.sync.apply(try OrcaAccountList.parse(harness.orcaListData(selecting: Self.idA)))
        #expect(!changes.contains { if case .activeChanged = $0 { true } else { false } })
        let state = try #require(try await harness.vault.activeState(.code))
        #expect(state.accountId == id)
        #expect(state.changedBy == .switchboard)
    }

    @Test func aNativeSwitchToSystemDefaultIsPushedAsSystem() async throws {
        let harness = try await notRunning(selecting: Self.idA)
        harness.clock.advance(by: 1)
        try await harness.provider.switchTo(accountId: Account.systemId, origin: .shortcut)
        try startOrca(harness, selecting: Self.idA)
        harness.clock.advance(by: 1)
        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .pushed(Account.systemId))
        #expect(harness.orcaSelects == ["system"])
        #expect(harness.pointerPath == "")
    }

    @Test func aFailedPushIsTriedAgainAtTheNextReconcile() async throws {
        let harness = try await notRunning()
        let id = try await harness.accountId(orcaId: Self.idA)
        harness.clock.advance(by: 1)
        try await harness.provider.switchTo(accountId: id, origin: .switchboard)
        try startOrca(harness, selecting: nil)
        try harness.orca?.answer("account-select", OrcaFixtures.data("error.invalid-argument.json"), exit: 1)
        harness.clock.advance(by: 1)

        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .pushFailed(id))
        #expect(try await harness.codeEvents().last?.result == .failed)
        #expect(try await harness.vault.activeState(.code)?.accountId == id)
        #expect(harness.pointerPath == harness.orcaHome(Self.idA).path)

        try harness.orca?.answer("account-select", Data(#"{"id":"local","ok":true,"result":{}}"#.utf8))
        harness.clock.advance(by: 1)
        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .pushed(id))
        #expect(harness.orcaSelects == [Self.idA, Self.idA])
    }

    @Test func aNativeSwitchToASwitchboardAccountIsNotPushedAndKeepsItsPointer() async throws {
        let harness = try await notRunning(selecting: Self.idA)
        let dir = try await harness.addSwitchboardAccount("acct-own")
        harness.clock.advance(by: 1)
        try await harness.provider.switchTo(accountId: "acct-own", origin: .switchboard)
        try startOrca(harness, selecting: Self.idA)
        harness.clock.advance(by: 1)

        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .unchanged)
        #expect(harness.orcaSelects.isEmpty)
        #expect(harness.pointerPath == dir.path)
        #expect(try await harness.vault.activeState(.code)?.accountId == "acct-own")
    }

    @Test func orcasNewerSelectionIsAppliedWithChangedByOrca() async throws {
        let harness = try ProviderHarness(orcaRunning: true)
        try await harness.listOrcaAccounts(selecting: nil)
        let idA = try await harness.accountId(orcaId: Self.idA)
        let idB = try await harness.accountId(orcaId: Self.idB)
        harness.clock.advance(by: 1)
        try await harness.provider.switchTo(accountId: idA, origin: .switchboard)
        try harness.orca?.answer("account-list", harness.orcaListData(selecting: Self.idB))
        let stream = await harness.provider.outcomes()
        harness.clock.advance(by: 1)

        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .appliedOrcaSelection(idB))
        #expect(harness.orcaSelects == [Self.idA])
        #expect(harness.pointerPath == harness.orcaHome(Self.idB).path)
        let state = try #require(try await harness.vault.activeState(.code))
        #expect(state.accountId == idB)
        #expect(state.changedBy == .orca)
        var iterator = stream.makeAsyncIterator()
        let homeB = URL(fileURLWithPath: harness.orcaHome(Self.idB).path)
        let expected = CodeSwitchOutcome(accountId: idB, configDir: homeB, changedBy: .orca, succeeded: true)
        #expect(await iterator.next() == expected)
        let changes = await harness.sync.apply(try OrcaAccountList.parse(harness.orcaListData(selecting: Self.idB)))
        #expect(!changes.contains { if case .activeChanged = $0 { true } else { false } })
    }

    @Test func withNothingStoredOrcasSelectionIsApplied() async throws {
        let harness = try ProviderHarness(orcaRunning: true)
        for id in [Self.idA, Self.idB] {
            try FileManager.default.createDirectory(at: harness.orcaHome(id), withIntermediateDirectories: true)
        }
        try harness.orca?.answer("account-list", harness.orcaListData(selecting: Self.idA))
        let result = await harness.provider.reconcileWithOrca(sync: harness.sync)
        let idA = try await harness.accountId(orcaId: Self.idA)
        #expect(result == .appliedOrcaSelection(idA))
        #expect(harness.pointerPath == harness.orcaHome(Self.idA).path)
    }

    @Test func anUnknownSelectionChangesNothing() async throws {
        let harness = try ProviderHarness(orcaRunning: true)
        try await harness.listOrcaAccounts(selecting: nil)
        var object = try JSONSerialization.jsonObject(with: harness.orcaListData(selecting: Self.idA))
            as? [String: Any] ?? [:]
        var result = object["result"] as? [String: Any] ?? [:]
        var claude = result["claude"] as? [String: Any] ?? [:]
        claude["activeAccountId"] = nil
        claude["activeAccountIdsByRuntime"] = nil
        result["claude"] = claude
        object["result"] = result
        try harness.orca?.answer("account-list", OrcaFixtures.encode(object))
        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .unchanged)
        #expect(try await harness.vault.activeState(.code) == nil)
        #expect(!FileManager.default.fileExists(atPath: harness.home.root.pointerFile.path))
    }

    @Test func orcaNotRunningChangesNothing() async throws {
        let harness = try await notRunning()
        let id = try await harness.accountId(orcaId: Self.idA)
        try await harness.provider.switchTo(accountId: id, origin: .switchboard)
        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .orcaNotRunning)
        #expect(harness.orcaSelects.isEmpty)
        #expect(!(harness.orca?.calls.contains("account list --json") ?? true))
    }

    @Test func anUnreadableListChangesNothing() async throws {
        let harness = try await notRunning()
        let id = try await harness.accountId(orcaId: Self.idA)
        harness.clock.advance(by: 1)
        try await harness.provider.switchTo(accountId: id, origin: .switchboard)
        try startOrca(harness, selecting: nil)
        try harness.orca?.answer("account-list", Data("not json".utf8))
        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .readFailed)
        #expect(harness.orcaSelects.isEmpty)
        #expect(try await harness.vault.activeState(.code)?.accountId == id)
    }
}
