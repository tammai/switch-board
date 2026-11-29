import Foundation
import Testing
@testable import SwitchboardShared

/// An adoption is one Vault transaction (contract K5.3).
@Suite struct AdoptTransactionTests {
    /// Orca account A listed, then removed in Orca, holding the account UUID `u-a`.
    private func hiddenAccount(_ harness: ProviderHarness) async throws -> Account {
        try await harness.listOrcaAccounts()
        _ = await harness.sync.apply(try OrcaAccountList.parse(
            harness.orcaListData(selecting: nil, accounts: [ProviderHarness.idB])))
        var hidden = try #require(try await harness.vault.account(id: harness.accountId(orcaId: ProviderHarness.idA)))
        hidden.accountUuid = "u-a"
        try await harness.vault.save(hidden)
        return hidden
    }

    @Test func aRefusedAdoptionLeavesTheHiddenAccountItsUuidAndStoresNothing() async throws {
        let harness = try ProviderHarness()
        let hidden = try await hiddenAccount(harness)
        let dir = try ProfileSharing(root: harness.home.root).createHome(accountId: "acct-native")
        try harness.signIn(dir, accountUuid: "u-a", orgUuid: hidden.orgUuid, email: "user2@example.com")

        await #expect(throws: VaultError.secretRejected) {
            try await harness.profiles.adopt(accountId: "acct-native", label: "Mine " + fakeAccessToken(),
                                             shareHistory: false)
        }

        #expect(try await harness.vault.account(id: hidden.id)?.accountUuid == "u-a")
        #expect(try await harness.vault.account(id: "acct-native") == nil)
        #expect(try await harness.vault.codeProfile(accountId: "acct-native") == nil)
    }

    @Test func aSuccessfulAdoptionReleasesTheUuidAndStoresTheAccountAndProfile() async throws {
        let harness = try ProviderHarness()
        let hidden = try await hiddenAccount(harness)
        let dir = try ProfileSharing(root: harness.home.root).createHome(accountId: "acct-native")
        try harness.signIn(dir, accountUuid: "u-a", orgUuid: hidden.orgUuid, email: "user2@example.com")

        _ = try await harness.profiles.adopt(accountId: "acct-native", label: "Mine", shareHistory: false)

        #expect(try await harness.vault.account(id: hidden.id)?.accountUuid == nil)
        #expect(try await harness.vault.account(id: "acct-native")?.accountUuid == "u-a")
        #expect(try await harness.vault.codeProfile(accountId: "acct-native")?.configDir == dir.path)
    }
}

/// The pending-push rule reads the newest successful Code switch, however many events came after (contract K3.2).
@Suite struct PendingPushWindowTests {
    @Test func aNativeSwitchIsStillPushedAfterMoreThanFiftyNewerEvents() async throws {
        let harness = try ProviderHarness(orcaInstalled: true)
        try await harness.listOrcaAccounts(selecting: nil)
        let id = try await harness.accountId(orcaId: ProviderHarness.idA)
        let other = try await harness.accountId(orcaId: ProviderHarness.idB)
        harness.clock.advance(by: 1)
        try await harness.provider.switchTo(accountId: id, origin: .switchboard)
        for index in 0..<60 {
            harness.clock.advance(by: 1)
            let desktop = index.isMultiple(of: 2)
            try await harness.vault.append(SwitchEvent(
                id: UUID().uuidString, occurredAt: harness.clock.now(), surface: desktop ? .desktop : .code,
                via: .native, fromAccountId: id, toAccountId: other, result: desktop ? .succeeded : .failed,
                restarted: 0, keptRunning: 0, error: desktop ? nil : "refused"))
        }
        try harness.orca?.answer("status", fixture: "status.json")
        try harness.orca?.answer("account-list", harness.orcaListData(selecting: nil))
        harness.clock.advance(by: 1)

        #expect(await harness.provider.reconcileWithOrca(sync: harness.sync) == .pushed(id))
        #expect(harness.orcaSelects == [ProviderHarness.idA])
    }
}

/// No Keychain client answers an existence question by reading the secret (contract K5.1).
@Suite struct KeychainExistsRequiredTests {
    private static let keychainSource = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("SwitchboardShared/Core/Keychain.swift")

    @Test func theProtocolHasNoDefaultItemExists() throws {
        let source = try String(contentsOf: Self.keychainSource, encoding: .utf8)
        let extensions = source.components(separatedBy: "extension KeychainClient").dropFirst()
        for body in extensions {
            let block = body.prefix { $0 != "}" }
            #expect(!block.contains("itemExists"), "a default itemExists reads the secret")
        }
        #expect(source.contains("func itemExists(service: String, account: String) async throws -> Bool"))
    }

    @Test func existingServiceReadsNoSecret() async throws {
        let home = try TempHome()
        let keychain = FakeKeychain()
        let profile = try home.folder("profiles/acc-1/home")
        keychain.seed(service: ClaudeKeychainNaming.service(forConfigDir: profile.path), account: "someone",
                      data: fakeCredentialBytes())
        let lookup = ProfileCredentialLookup(keychain: keychain, home: home.url, environment: ["USER": "someone"])

        #expect(try await lookup.existingService(configDir: profile) != nil)
        #expect(keychain.recordedSecretReads.isEmpty)
    }
}

/// `OrcaSync` runs only inside the `CodeProvider` that claimed it (contract K1.6, B4.6).
@Suite struct OrcaSyncOwnerTests {
    private func listCalls(_ harness: ProviderHarness) -> Int {
        (harness.orca?.calls ?? []).filter { $0.hasPrefix("account list") }.count
    }

    private func running() async throws -> (ProviderHarness, OrcaBackend) {
        let harness = try ProviderHarness(orcaRunning: true)
        try await harness.listOrcaAccounts(selecting: nil)
        let backend = try #require(harness.orca).backend()
        return (harness, backend)
    }

    @Test func beforeAnyClaimDirectCallsWorkAsBefore() async throws {
        let (harness, backend) = try await running()
        try harness.orca?.answer("account-list", harness.orcaListData(selecting: ProviderHarness.idA))
        let changes = try await harness.sync.sync(using: backend)
        #expect(changes.contains { if case .activeChanged = $0 { true } else { false } })
    }

    @Test func afterTheProviderSyncedDirectSyncIsRefused() async throws {
        let (harness, backend) = try await running()
        _ = await harness.provider.syncOrca(sync: harness.sync)
        try harness.orca?.answer("account-list", harness.orcaListData(selecting: ProviderHarness.idA))
        let before = listCalls(harness)

        await #expect(throws: OrcaSyncError.ownedByCodeProvider) {
            _ = try await harness.sync.sync(using: backend)
        }

        #expect(listCalls(harness) == before)
        #expect(try await harness.vault.activeState(.code)?.accountId != harness.accountId(orcaId: ProviderHarness.idA))
    }

    @Test func afterTheProviderSyncedPollAndTriggerReadNothing() async throws {
        let (harness, backend) = try await running()
        _ = await harness.provider.syncOrca(sync: harness.sync)
        try harness.orca?.answer("account-list", harness.orcaListData(selecting: ProviderHarness.idA))
        let before = listCalls(harness)

        await harness.sync.trigger(using: backend).value
        let polling = Task { await harness.sync.poll(using: backend, intervalSeconds: 30) }
        try await Task.sleep(for: .milliseconds(500))
        polling.cancel()
        await polling.value

        #expect(listCalls(harness) == before)
        #expect(try await harness.vault.activeState(.code)?.accountId != harness.accountId(orcaId: ProviderHarness.idA))
    }

    @Test func theOwnersSyncStillAppliesOrcasChanges() async throws {
        let (harness, _) = try await running()
        _ = await harness.provider.syncOrca(sync: harness.sync)
        try harness.orca?.answer("account-list", harness.orcaListData(selecting: ProviderHarness.idA))

        let changes = await harness.provider.syncOrca(sync: harness.sync)

        #expect(changes.contains { if case .activeChanged = $0 { true } else { false } })
        #expect(try await harness.vault.activeState(.code)?.accountId == harness.accountId(orcaId: ProviderHarness.idA))
    }

    @Test func aSecondProviderCannotSyncThroughAClaimedSync() async throws {
        let (harness, _) = try await running()
        _ = await harness.provider.syncOrca(sync: harness.sync)
        let second = CodeProvider(root: harness.home.root, vault: harness.vault,
                                  resolver: try #require(harness.orca).resolver(), profiles: harness.profiles,
                                  clock: harness.clock, log: harness.logs.log)
        try harness.orca?.answer("account-list", harness.orcaListData(selecting: ProviderHarness.idA))
        let before = listCalls(harness)

        #expect(await second.syncOrca(sync: harness.sync).isEmpty)
        #expect(await second.reconcileWithOrca(sync: harness.sync) == .unchanged)

        #expect(listCalls(harness) == before)
        #expect(try await harness.vault.activeState(.code)?.accountId != harness.accountId(orcaId: ProviderHarness.idA))
    }
}
