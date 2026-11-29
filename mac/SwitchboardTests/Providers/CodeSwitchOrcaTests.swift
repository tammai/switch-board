import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct CodeSwitchOrcaTests {
    @Test func anOrcaOwnedAccountIsSelectedInOrcaBeforeThePointerMoves() async throws {
        let harness = try ProviderHarness(orcaRunning: true)
        try await harness.listOrcaAccounts()
        let id = try await harness.accountId(orcaId: ProviderHarness.idA)
        let pointerAtSelect = LockedBox<String??>(nil)
        defer { harness.runner.afterSelect.mutate { $0 = nil } }
        harness.runner.afterSelect.mutate { hook in
            hook = { pointerAtSelect.mutate { $0 = .some(harness.pointerPath) } }
        }

        let event = try await harness.provider.switchTo(accountId: id, origin: .switchboard)

        #expect(harness.orcaSelects == [ProviderHarness.idA])
        #expect(harness.orca?.calls.contains(
            "account select --agent claude --account \(ProviderHarness.idA) --json") == true)
        #expect(pointerAtSelect.value == .some(""))
        #expect(harness.pointerPath == harness.orcaHome(ProviderHarness.idA).path)
        #expect(event.via == .orca)
        #expect(event.result == .succeeded)
        #expect(try await harness.vault.activeState(.code)?.accountId == id)
    }

    @Test func systemDefaultIsSelectedInOrcaAsSystem() async throws {
        let harness = try ProviderHarness(orcaRunning: true)
        try await harness.listOrcaAccounts()
        let id = try await harness.accountId(orcaId: ProviderHarness.idA)
        try await harness.provider.switchTo(accountId: id, origin: .switchboard)
        let event = try await harness.provider.switchTo(accountId: Account.systemId, origin: .widget)
        #expect(harness.orcaSelects == [ProviderHarness.idA, "system"])
        #expect(event.via == .orca)
        #expect(harness.pointerPath == "")
    }

    @Test func aSwitchboardOwnedAccountNeverRunsOrcaSelect() async throws {
        let harness = try ProviderHarness(orcaRunning: true)
        let dir = try await harness.addSwitchboardAccount("acct-a")
        let event = try await harness.provider.switchTo(accountId: "acct-a", origin: .switchboard)
        #expect(harness.orcaSelects.isEmpty)
        #expect(event.via == .native)
        #expect(harness.pointerPath == dir.path)
    }

    @Test func theUseOrcaSettingOffSwitchesNatively() async throws {
        let harness = try ProviderHarness(orcaRunning: true)
        try await harness.listOrcaAccounts()
        var settings = AppSettings()
        settings.useOrca = false
        try await harness.vault.save(settings)
        let id = try await harness.accountId(orcaId: ProviderHarness.idA)
        let event = try await harness.provider.switchTo(accountId: id, origin: .switchboard)
        #expect(harness.orcaSelects.isEmpty)
        #expect(event.via == .native)
    }
}

@Suite struct CodeSwitchOrcaFailureTests {
    @Test func aFailedOrcaSelectLeavesThePointerAndPutsThePreviousStateBack() async throws {
        let harness = try ProviderHarness(orcaRunning: true)
        let dir = try await harness.addSwitchboardAccount("acct-a")
        try await harness.provider.switchTo(accountId: "acct-a", origin: .widget)
        let before = try #require(try await harness.vault.activeState(.code))
        try await harness.listOrcaAccounts()
        let id = try await harness.accountId(orcaId: ProviderHarness.idA)
        let secret = "sk-ant-" + "oat01-" + String(repeating: "Qx7", count: 20)
        try harness.orca?.answer("account-select", Data(
            #"{"id":"local","ok":false,"error":{"code":"internal","message":"token \#(secret) refused"}}"#.utf8),
            exit: 1)
        harness.clock.advance(by: 5)

        await #expect {
            try await harness.provider.switchTo(accountId: id, origin: .switchboard)
        } throws: { error in
            guard case CodeSwitchError.backendFailed(let text) = error else { return false }
            return !text.contains(secret) && !text.contains("Qx7Qx7Qx7")
        }

        #expect(harness.pointerPath == dir.path)
        #expect(try await harness.vault.activeState(.code) == before)
        let events = try await harness.codeEvents()
        #expect(events.count == 2)
        let failed = try #require(events.last)
        #expect(failed.result == .failed)
        #expect(failed.via == .orca)
        #expect(failed.fromAccountId == "acct-a")
        #expect(failed.toAccountId == id)
        #expect(failed.error != nil)
        #expect(failed.error?.contains("Qx7Qx7Qx7") == false)
        #expect(!harness.logs.lines.contains { $0.contains("Qx7Qx7Qx7") })
    }

    @Test func aFailedSelectWithNothingStoredBeforeLeavesSystemDefaultActive() async throws {
        let harness = try ProviderHarness(orcaRunning: true)
        try await harness.listOrcaAccounts()
        let id = try await harness.accountId(orcaId: ProviderHarness.idA)
        try harness.orca?.answer("account-select", OrcaFixtures.data("error.invalid-argument.json"), exit: 1)
        await #expect(throws: CodeSwitchError.self) {
            try await harness.provider.switchTo(accountId: id, origin: .switchboard)
        }
        #expect(try await harness.vault.activeState(.code)?.accountId == Account.systemId)
        #expect(!FileManager.default.fileExists(atPath: harness.home.root.pointerFile.path))
        #expect(try await harness.codeEvents().first?.fromAccountId == nil)
    }
}

@Suite struct CodeSwitchOrcaOnceTests {
    @Test func anOrcaSyncReadDuringAndAfterTheSelectAppliesNothing() async throws {
        let harness = try ProviderHarness(orcaRunning: true)
        try await harness.listOrcaAccounts(selecting: nil)
        let id = try await harness.accountId(orcaId: ProviderHarness.idA)
        let selected = try OrcaAccountList.parse(harness.orcaListData(selecting: ProviderHarness.idA))
        let during = LockedBox<[OrcaSyncChange]?>(nil)
        defer { harness.runner.afterSelect.mutate { $0 = nil } }
        harness.runner.afterSelect.mutate { hook in
            hook = {
                let changes = await harness.sync.apply(selected)
                during.mutate { $0 = changes }
            }
        }

        try await harness.provider.switchTo(accountId: id, origin: .shortcut)
        let after = await harness.sync.apply(selected)

        let changesDuring = try #require(during.value)
        #expect(!changesDuring.contains { if case .activeChanged = $0 { true } else { false } })
        #expect(!after.contains { if case .activeChanged = $0 { true } else { false } })
        let state = try #require(try await harness.vault.activeState(.code))
        #expect(state.accountId == id)
        #expect(state.changedBy == .shortcut)
        #expect(harness.pointerPath == harness.orcaHome(ProviderHarness.idA).path)
        #expect(try await harness.codeEvents().count == 1)
    }

    @Test func aLaterChangeInOrcaIsStillApplied() async throws {
        let harness = try ProviderHarness(orcaRunning: true)
        try await harness.listOrcaAccounts(selecting: nil)
        let idA = try await harness.accountId(orcaId: ProviderHarness.idA)
        let idB = try await harness.accountId(orcaId: ProviderHarness.idB)
        try await harness.provider.switchTo(accountId: idA, origin: .switchboard)
        _ = await harness.sync.apply(try OrcaAccountList.parse(harness.orcaListData(selecting: ProviderHarness.idA)))
        let changes = await harness.sync.apply(
            try OrcaAccountList.parse(harness.orcaListData(selecting: ProviderHarness.idB)))
        #expect(changes.contains(.activeChanged(previous: idA, current: idB)))
    }
}
