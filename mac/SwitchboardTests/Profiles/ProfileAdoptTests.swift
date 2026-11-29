import Foundation
import Testing
@testable import SwitchboardShared

/// A temp home, a Vault and a fake Keychain wired into a `ProfileManager`.
struct ProfileFixture {
    let home: TempHome
    let vault: Vault
    let keychain = FakeKeychain()
    let clock = FakeClock()
    let manager: ProfileManager

    init(vault: Vault? = nil, home: TempHome? = nil) throws {
        let home = try home ?? TempHome()
        let vault = try vault ?? Vault.inMemory()
        self.home = home
        self.vault = vault
        manager = ProfileManager(root: home.root, vault: vault, keychain: keychain,
                                 environment: ["USER": "someone"], clock: clock)
    }

    /// Creates a managed profile and writes its identity as Claude Code would after a login.
    @discardableResult
    func signedInProfile(_ accountId: String, accountUuid: String = "u1", orgUuid: String? = "o1",
                         withCredentials: Bool = true) throws -> URL {
        let dir = try ProfileSharing(root: home.root).createHome(accountId: accountId)
        var account: [String: Any] = ["accountUuid": accountUuid, "emailAddress": "\(accountId)@example.com"]
        if let orgUuid { account["organizationUuid"] = orgUuid; account["organizationName"] = "Org \(orgUuid)" }
        let json = try JSONSerialization.data(withJSONObject: ["oauthAccount": account])
        try json.write(to: dir.appendingPathComponent(".claude.json"))
        if withCredentials {
            keychain.seed(service: ClaudeKeychainNaming.service(forConfigDir: dir.path), account: "someone",
                          data: fakeCredentialBytes())
        }
        return dir
    }
}

@Suite struct ProfileAdoptTests {
    @Test func adoptingASignedInProfileStoresItsAccountAndProfile() async throws {
        let fixture = try ProfileFixture()
        try fixture.home.write("x", to: ".claude/skills/keep.md")
        let dir = try fixture.signedInProfile("acct-1")
        _ = try ProfileSharing(root: fixture.home.root).share(accountId: "acct-1", shareHistory: true)

        let account = try await fixture.manager.adopt(accountId: "acct-1", label: "Work", shareHistory: true)

        #expect(account.id == "acct-1")
        #expect(account.owner == .switchboard)
        #expect(account.label == "Work")
        #expect(account.accountUuid == "u1")
        #expect(account.orgUuid == "o1")
        #expect(account.orgName == "Org o1")
        #expect(account.email == "acct-1@example.com")
        #expect(try await fixture.vault.account(id: "acct-1") == account)
        let profile = try #require(try await fixture.vault.codeProfile(accountId: "acct-1"))
        #expect(profile.configDir == dir.path)
        #expect(profile.sharedLinks == ["skills"])
        #expect(profile.shareHistory)
        #expect(profile.status == .ready)
        #expect(profile.lastVerifiedAt == fixture.clock.now())
    }

    @Test func aDuplicateAccountAndOrganisationIsRefusedAndNothingIsStored() async throws {
        let fixture = try ProfileFixture()
        try fixture.signedInProfile("acct-1")
        _ = try await fixture.manager.adopt(accountId: "acct-1", label: "Work", shareHistory: false)
        try fixture.signedInProfile("acct-2")

        await #expect(throws: ProfileError.duplicate(existingAccountId: "acct-1")) {
            _ = try await fixture.manager.adopt(accountId: "acct-2", label: "Again", shareHistory: false)
        }
        #expect(try await fixture.vault.account(id: "acct-2") == nil)
        #expect(try await fixture.vault.codeProfile(accountId: "acct-2") == nil)
    }

    @Test func aDuplicateWithoutOrganisationIsRefused() async throws {
        let fixture = try ProfileFixture()
        try fixture.signedInProfile("acct-1", orgUuid: nil)
        _ = try await fixture.manager.adopt(accountId: "acct-1", label: "Me", shareHistory: false)
        try fixture.signedInProfile("acct-2", orgUuid: nil)

        await #expect(throws: ProfileError.duplicate(existingAccountId: "acct-1")) {
            _ = try await fixture.manager.adopt(accountId: "acct-2", label: "Me again", shareHistory: false)
        }
    }

    @Test func theSameAccountInAnotherOrganisationIsAccepted() async throws {
        let fixture = try ProfileFixture()
        try fixture.signedInProfile("acct-1", orgUuid: "o1")
        _ = try await fixture.manager.adopt(accountId: "acct-1", label: "Work", shareHistory: false)
        try fixture.signedInProfile("acct-2", orgUuid: "o2")

        let second = try await fixture.manager.adopt(accountId: "acct-2", label: "Other org", shareHistory: false)

        #expect(second.orgUuid == "o2")
    }

    @Test func aProfileThatIsNotSignedInIsRefused() async throws {
        let fixture = try ProfileFixture()
        _ = try ProfileSharing(root: fixture.home.root).createHome(accountId: "acct-1")

        await #expect(throws: ProfileError.notSignedIn) {
            _ = try await fixture.manager.adopt(accountId: "acct-1", label: "Work", shareHistory: false)
        }
        #expect(try await fixture.vault.account(id: "acct-1") == nil)
    }

    @Test func anUnknownIdentityIsRefused() async throws {
        let fixture = try ProfileFixture()
        let dir = try ProfileSharing(root: fixture.home.root).createHome(accountId: "acct-1")
        try Data(#"{"oauthAccount": {"accountUuid": 1}}"#.utf8).write(to: dir.appendingPathComponent(".claude.json"))

        await #expect(throws: ProfileError.identityUnknown) {
            _ = try await fixture.manager.adopt(accountId: "acct-1", label: "Work", shareHistory: false)
        }
        #expect(try await fixture.vault.account(id: "acct-1") == nil)
    }

    @Test func aConfigDirAnotherAccountUsesIsRefused() async throws {
        let fixture = try ProfileFixture()
        let dir = try fixture.signedInProfile("acct-1", accountUuid: "u9")
        try await fixture.vault.save(Account(
            id: "other", label: "Other", color: nil, email: nil, accountUuid: "u0", orgUuid: nil, orgName: nil,
            plan: nil, owner: .switchboard, orcaAccountId: nil, removedInOrca: false,
            createdAt: fixture.clock.now(), updatedAt: fixture.clock.now(), orcaSyncedAt: nil))
        try await fixture.vault.save(CodeProfile(accountId: "other", configDir: dir.path, sharedLinks: [],
                                                 shareHistory: false, status: .ready, lastVerifiedAt: nil))

        await #expect(throws: ProfileError.configDirInUse(accountId: "other")) {
            _ = try await fixture.manager.adopt(accountId: "acct-1", label: "Work", shareHistory: false)
        }
        #expect(try await fixture.vault.account(id: "acct-1") == nil)
    }

    @Test func anInvalidAccountIdIsRefused() async throws {
        let fixture = try ProfileFixture()
        await #expect(throws: ProfileError.invalidAccountId) {
            _ = try await fixture.manager.adopt(accountId: "../x", label: "Work", shareHistory: false)
        }
    }
}

@Suite struct ProfileSecretTests {
    @Test func noByteOfTheSecretReachesTheVault() async throws {
        let home = try TempHome()
        try FileManager.default.createDirectory(at: home.root.appSupportDir, withIntermediateDirectories: true)
        let fixture = try ProfileFixture(vault: try Vault(databaseURL: home.root.databaseFile), home: home)
        let dir = try fixture.signedInProfile("acct-1")

        _ = try await fixture.manager.adopt(accountId: "acct-1", label: "Work", shareHistory: false)
        #expect(try await fixture.manager.status(configDir: dir) == .ready)

        let secret = String(repeating: "Zq9", count: 20)
        let files = try FileManager.default.contentsOfDirectory(at: home.root.appSupportDir,
                                                                includingPropertiesForKeys: nil)
        let dbFiles = files.filter { $0.lastPathComponent.hasPrefix("switchboard.db") }
        #expect(!dbFiles.isEmpty)
        for file in dbFiles {
            let bytes = try Data(contentsOf: file)
            #expect(bytes.range(of: Data(secret.utf8)) == nil)
            #expect(bytes.range(of: Data("sk-ant-".utf8)) == nil)
        }
    }
}
