import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct CodeSwitchRefusalTests {
    /// Asserts a refused switch left everything as it was.
    func expectUntouched(_ harness: ProviderHarness, pointerBefore: String?) async throws {
        #expect(harness.pointerPath == pointerBefore)
        #expect(try await harness.vault.activeState(.code)?.accountId == "acct-a")
        #expect(try await harness.codeEvents().count == 1)
        #expect(harness.orcaSelects.isEmpty)
    }

    func prepared() async throws -> (ProviderHarness, String?) {
        let harness = try ProviderHarness(orcaRunning: true)
        try await harness.addSwitchboardAccount("acct-a")
        try await harness.provider.switchTo(accountId: "acct-a", origin: .switchboard)
        return (harness, harness.pointerPath)
    }

    @Test func anUnknownAccountIsRefused() async throws {
        let (harness, before) = try await prepared()
        await #expect(throws: CodeSwitchError.unknownAccount) {
            try await harness.provider.switchTo(accountId: "nobody", origin: .switchboard)
        }
        try await expectUntouched(harness, pointerBefore: before)
    }

    @Test func anAccountRemovedInOrcaIsRefused() async throws {
        let (harness, before) = try await prepared()
        try await harness.listOrcaAccounts()
        let hiddenId = try await harness.accountId(orcaId: ProviderHarness.idA)
        _ = await harness.sync.apply(try OrcaAccountList.parse(
            harness.orcaListData(selecting: nil, accounts: [ProviderHarness.idB])))
        await #expect(throws: CodeSwitchError.removedInOrca) {
            try await harness.provider.switchTo(accountId: hiddenId, origin: .switchboard)
        }
        try await expectUntouched(harness, pointerBefore: before)
    }

    @Test func anAccountWithoutAProfileIsRefused() async throws {
        let (harness, before) = try await prepared()
        let now = harness.clock.now()
        try await harness.vault.save(Account(id: "bare", label: "Bare", color: nil, email: nil, accountUuid: nil,
                                             orgUuid: nil, orgName: nil, plan: nil, owner: .switchboard,
                                             orcaAccountId: nil, removedInOrca: false, createdAt: now,
                                             updatedAt: now, orcaSyncedAt: nil))
        await #expect(throws: CodeSwitchError.noProfile) {
            try await harness.provider.switchTo(accountId: "bare", origin: .switchboard)
        }
        try await expectUntouched(harness, pointerBefore: before)
    }

    @Test func anAccountWhoseProfileFolderIsGoneIsRefused() async throws {
        let (harness, before) = try await prepared()
        let dir = try await harness.addSwitchboardAccount("acct-b")
        try FileManager.default.removeItem(at: dir)
        await #expect(throws: CodeSwitchError.profileMissing) {
            try await harness.provider.switchTo(accountId: "acct-b", origin: .switchboard)
        }
        try await expectUntouched(harness, pointerBefore: before)
    }

    @Test func aProfilePathThatIsAFileIsRefused() async throws {
        let (harness, before) = try await prepared()
        let dir = try await harness.addSwitchboardAccount("acct-b")
        try FileManager.default.removeItem(at: dir)
        try Data("x".utf8).write(to: dir)
        await #expect(throws: CodeSwitchError.profileMissing) {
            try await harness.provider.switchTo(accountId: "acct-b", origin: .switchboard)
        }
        try await expectUntouched(harness, pointerBefore: before)
    }

    @Test func theOrcaOriginIsRefused() async throws {
        let (harness, before) = try await prepared()
        try await harness.addSwitchboardAccount("acct-b")
        await #expect(throws: CodeSwitchError.invalidOrigin) {
            try await harness.provider.switchTo(accountId: "acct-b", origin: .orca)
        }
        try await expectUntouched(harness, pointerBefore: before)
    }
}

@Suite struct CodeSwitchNativeTests {
    @Test func switchingAToBToSystemToAPointsNewLaunchesAtEachAccount() async throws {
        let harness = try ProviderHarness()
        let dirA = try await harness.addSwitchboardAccount("acct-a")
        let dirB = try await harness.addSwitchboardAccount("acct-b")
        let claudeFile = try harness.home.write("{\"theme\":\"dark\"}", to: ".claude/settings.json")

        struct Step {
            let id: String
            let origin: ChangedBy
            let path: String
        }
        let steps = [
            Step(id: "acct-a", origin: .switchboard, path: dirA.path),
            Step(id: "acct-b", origin: .widget, path: dirB.path),
            Step(id: Account.systemId, origin: .shortcut, path: ""),
            Step(id: "acct-a", origin: .switchboard, path: dirA.path)
        ]
        for step in steps {
            let (id, origin, path) = (step.id, step.origin, step.path)
            harness.clock.advance(by: 1)
            let event = try await harness.provider.switchTo(accountId: id, origin: origin)
            #expect(harness.pointerPath == path)
            let state = try #require(try await harness.vault.activeState(.code))
            #expect(state.accountId == id)
            #expect(state.changedBy == origin)
            #expect(state.since == harness.clock.now())
            #expect(event.result == .succeeded)
            #expect(event.via == .native)
        }
        let data = try Data(contentsOf: harness.home.root.pointerFile)
        #expect(String(bytes: data, encoding: .utf8) == dirA.standardizedFileURL.path)

        let events = try await harness.codeEvents()
        #expect(events.map(\.toAccountId) == ["acct-a", "acct-b", Account.systemId, "acct-a"])
        #expect(events.map(\.fromAccountId) == [nil, "acct-a", "acct-b", Account.systemId])
        #expect(events.allSatisfy { $0.result == .succeeded && $0.restarted == 0 && $0.keptRunning == 0 })
        #expect(events.allSatisfy { $0.error == nil && $0.via == .native })

        #expect(harness.keychain.recordedLookups.isEmpty)
        #expect(try String(contentsOf: claudeFile, encoding: .utf8) == "{\"theme\":\"dark\"}")
        let claudeNames = try FileManager.default.contentsOfDirectory(atPath: harness.home.root.claudeDefaultDir.path)
        #expect(claudeNames == ["settings.json"])
    }

    @Test func switchingToSystemDefaultWritesAnEmptyPointer() async throws {
        let harness = try ProviderHarness()
        try await harness.addSwitchboardAccount("acct-a")
        try await harness.provider.switchTo(accountId: "acct-a", origin: .switchboard)
        try await harness.provider.switchTo(accountId: Account.systemId, origin: .switchboard)
        #expect(try Data(contentsOf: harness.home.root.pointerFile).isEmpty)
    }

    @Test func anOrcaOwnedAccountSwitchesNativelyWhenOrcaIsNotRunning() async throws {
        let harness = try ProviderHarness(orcaInstalled: true)
        try await harness.listOrcaAccounts()
        let id = try await harness.accountId(orcaId: ProviderHarness.idA)
        let event = try await harness.provider.switchTo(accountId: id, origin: .switchboard)
        #expect(event.via == .native)
        #expect(harness.pointerPath == harness.orcaHome(ProviderHarness.idA).standardizedFileURL.path)
        #expect(harness.orcaSelects.isEmpty)
    }
}

@Suite struct CodeAccountListTests {
    @Test func systemDefaultIsListedFirstAndIsNotRemovable() async throws {
        let harness = try ProviderHarness()
        harness.clock.advance(by: -100_000)
        try await harness.addSwitchboardAccount("acct-early")
        harness.clock.advance(by: 200_000)
        try await harness.listOrcaAccounts()
        let accounts = try await harness.provider.accounts()
        #expect(accounts.first?.id == Account.systemId)
        #expect(accounts.count == 4)
        let system = try #require(accounts.first)
        #expect(!CodeProvider.isRemovable(system))
        let orcaOwned = try #require(accounts.first { $0.owner == .orca })
        #expect(!CodeProvider.isRemovable(orcaOwned))
        let own = try #require(accounts.first { $0.id == "acct-early" })
        #expect(CodeProvider.isRemovable(own))
    }

    @Test func accountsRemovedInOrcaAreNotListed() async throws {
        let harness = try ProviderHarness()
        try await harness.listOrcaAccounts()
        _ = await harness.sync.apply(try OrcaAccountList.parse(
            harness.orcaListData(selecting: nil, accounts: [ProviderHarness.idB])))
        let accounts = try await harness.provider.accounts()
        #expect(accounts.map(\.orcaAccountId) == [nil, ProviderHarness.idB])
    }
}
