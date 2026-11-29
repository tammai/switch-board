import Foundation
import Security
import Testing
@testable import SwitchboardShared

@Suite struct KeychainExistenceTests {
    @Test func aStatusCheckAsksOnlyWhetherTheItemExists() async throws {
        let harness = try ProviderHarness()
        let dir = try await harness.addSwitchboardAccount("acct-a")
        try harness.signIn(dir, accountUuid: "uuid-acct-a", email: "acct-a@example.com")
        #expect(try await harness.profiles.status(configDir: dir) == .ready)
        #expect(!harness.keychain.recordedLookups.isEmpty)
        #expect(harness.keychain.recordedSecretReads.isEmpty)
    }

    @Test func anAdoptionAsksOnlyWhetherTheItemExists() async throws {
        let harness = try ProviderHarness()
        let dir = try ProfileSharing(root: harness.home.root).createHome(accountId: "acct-new")
        try harness.signIn(dir, accountUuid: "u-new", email: "new@example.com")
        _ = try await harness.profiles.adopt(accountId: "acct-new", label: "New", shareHistory: false)
        #expect(!harness.keychain.recordedLookups.isEmpty)
        #expect(harness.keychain.recordedSecretReads.isEmpty)
    }

    @Test func aMissingItemIsNeedsSignInAndAKeychainErrorIsReported() async throws {
        let harness = try ProviderHarness()
        let dir = try await harness.addSwitchboardAccount("acct-a")
        try harness.signIn(dir, accountUuid: "uuid-acct-a", email: "acct-a@example.com", withCredentials: false)
        #expect(try await harness.profiles.status(configDir: dir) == .needsSignIn)
        harness.keychain.fail(with: errSecInteractionNotAllowed)
        await #expect(throws: KeychainError(status: errSecInteractionNotAllowed)) {
            try await harness.profiles.status(configDir: dir)
        }
    }

    @Test func theRealExistenceQueryAsksForNoDataAndNoAttributes() {
        let query = SystemKeychainClient.existenceQuery(service: "Claude Code-credentials-abcd1234", account: "me")
        #expect(query[kSecReturnData as String] == nil)
        #expect(query[kSecReturnAttributes as String] == nil)
        #expect(query[kSecReturnRef as String] == nil)
        #expect(query[kSecReturnPersistentRef as String] == nil)
        #expect(query[kSecAttrService as String] as? String == "Claude Code-credentials-abcd1234")
        #expect(query[kSecAttrAccount as String] as? String == "me")
        #expect((query[kSecClass as String] as? String) == (kSecClassGenericPassword as String))
    }
}

@Suite struct ProfileLoginStatusTests {
    @Test func anotherLoginInASwitchboardProfileNeedsSignIn() async throws {
        let harness = try ProviderHarness()
        let dir = try await harness.addSwitchboardAccount("acct-a", accountUuid: "u1", orgUuid: "o1")
        let account = try #require(try await harness.vault.account(id: "acct-a"))

        try harness.signIn(dir, accountUuid: "u2", orgUuid: "o1", email: "acct-a@example.com")
        #expect(try await harness.profiles.status(of: account, configDir: dir) == .needsSignIn)
        try harness.signIn(dir, accountUuid: "u1", orgUuid: "o2", email: "acct-a@example.com")
        #expect(try await harness.profiles.status(of: account, configDir: dir) == .needsSignIn)
        try harness.signIn(dir, accountUuid: "u1", email: "acct-a@example.com")
        #expect(try await harness.profiles.status(of: account, configDir: dir) == .needsSignIn)
        try harness.signIn(dir, accountUuid: "u1", orgUuid: "o1", email: "other@example.com")
        #expect(try await harness.profiles.status(of: account, configDir: dir) == .ready)
    }

    @Test func anOrcaAccountIsComparedByEmailAndOrganisation() async throws {
        let harness = try ProviderHarness()
        try await harness.listOrcaAccounts()
        let id = try await harness.accountId(orcaId: ProviderHarness.idA)
        let account = try #require(try await harness.vault.account(id: id))
        let dir = harness.orcaHome(ProviderHarness.idA)
        let org = try #require(account.orgUuid)

        try harness.signIn(dir, accountUuid: "any", orgUuid: org, email: "someone-else@example.com")
        #expect(try await harness.profiles.status(of: account, configDir: dir) == .needsSignIn)
        try harness.signIn(dir, accountUuid: "any", orgUuid: "another-org", email: "user2@example.com")
        #expect(try await harness.profiles.status(of: account, configDir: dir) == .needsSignIn)
        try harness.signIn(dir, accountUuid: "any", orgUuid: org, email: "User2@Example.com")
        #expect(try await harness.profiles.status(of: account, configDir: dir) == .ready)
    }

    @Test func refreshStatusStoresTheResultAndKeepsItOnAKeychainError() async throws {
        let harness = try ProviderHarness()
        let dir = try await harness.addSwitchboardAccount("acct-a", accountUuid: "u1")
        try harness.signIn(dir, accountUuid: "u2", email: "acct-a@example.com")
        harness.clock.advance(by: 60)

        #expect(try await harness.provider.refreshStatus(accountId: "acct-a") == .needsSignIn)
        let stored = try #require(try await harness.vault.codeProfile(accountId: "acct-a"))
        #expect(stored.status == .needsSignIn)
        #expect(stored.lastVerifiedAt == harness.clock.now())

        try harness.signIn(dir, accountUuid: "u1", email: "acct-a@example.com")
        harness.keychain.fail(with: errSecAuthFailed)
        harness.clock.advance(by: 60)
        await #expect(throws: KeychainError.self) {
            try await harness.provider.refreshStatus(accountId: "acct-a")
        }
        #expect(try await harness.vault.codeProfile(accountId: "acct-a") == stored)
    }

    @Test func refreshStatusDoesNotCheckSystemDefault() async throws {
        let harness = try ProviderHarness()
        #expect(try await harness.provider.refreshStatus(accountId: Account.systemId) == nil)
        #expect(harness.keychain.recordedLookups.isEmpty)
    }
}

@Suite struct HiddenOrcaReAddTests {
    func hideOrcaAccountA(_ harness: ProviderHarness) async throws -> Account {
        try await harness.listOrcaAccounts()
        _ = await harness.sync.apply(try OrcaAccountList.parse(
            harness.orcaListData(selecting: nil, accounts: [ProviderHarness.idB])))
        let id = try await harness.accountId(orcaId: ProviderHarness.idA)
        let hidden = try #require(try await harness.vault.account(id: id))
        #expect(hidden.removedInOrca)
        return hidden
    }

    @Test func aLoginRemovedInOrcaIsAddedNatively() async throws {
        let harness = try ProviderHarness()
        let hidden = try await hideOrcaAccountA(harness)
        let dir = try ProfileSharing(root: harness.home.root).createHome(accountId: "acct-native")
        try harness.signIn(dir, accountUuid: "u-a", orgUuid: hidden.orgUuid, email: "user2@example.com")
        let added = try await harness.profiles.adopt(accountId: "acct-native", label: "Mine", shareHistory: false)
        #expect(added.owner == .switchboard)
        #expect(try await harness.vault.account(id: hidden.id)?.removedInOrca == true)
    }

    @Test func aHiddenAccountHoldingTheSameAccountUuidGivesItUp() async throws {
        let harness = try ProviderHarness()
        var hidden = try await hideOrcaAccountA(harness)
        hidden.accountUuid = "u-a"
        try await harness.vault.save(hidden)
        let dir = try ProfileSharing(root: harness.home.root).createHome(accountId: "acct-native")
        try harness.signIn(dir, accountUuid: "u-a", orgUuid: hidden.orgUuid, email: "user2@example.com")

        let added = try await harness.profiles.adopt(accountId: "acct-native", label: "Mine", shareHistory: false)

        #expect(added.accountUuid == "u-a")
        let after = try #require(try await harness.vault.account(id: hidden.id))
        #expect(after.accountUuid == nil)
        #expect(after.removedInOrca)
        #expect(after.email == hidden.email)
    }

    @Test func aVisibleAccountWithTheSameLoginIsStillADuplicate() async throws {
        let harness = try ProviderHarness()
        try await harness.addSwitchboardAccount("acct-old", accountUuid: "u-a", orgUuid: "o1")
        let dir = try ProfileSharing(root: harness.home.root).createHome(accountId: "acct-native")
        try harness.signIn(dir, accountUuid: "u-a", orgUuid: "o1", email: "x@example.com")
        await #expect(throws: ProfileError.duplicate(existingAccountId: "acct-old")) {
            try await harness.profiles.adopt(accountId: "acct-native", label: "Mine", shareHistory: false)
        }
    }
}
