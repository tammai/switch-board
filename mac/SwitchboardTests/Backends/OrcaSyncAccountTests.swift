import Foundation
import Testing
@testable import SwitchboardShared

/// A Vault, pointer and sync on a temp home, fed lists built from the fixtures.
struct SyncHarness {
    let home: TempHome
    let vault: Vault
    let sync: OrcaSync
    let clock = FakeClock()

    init(log: AppLog = AppLog(category: "test")) throws {
        home = try TempHome()
        vault = try Vault.inMemory()
        sync = OrcaSync(vault: vault, pointer: Pointer(root: home.root), clock: clock, log: log)
    }

    static func list(_ fixture: String = "account-list.json",
                     _ edit: (inout [String: Any]) -> Void = { _ in }) throws -> OrcaAccountList {
        var object = try OrcaFixtures.object(fixture)
        edit(&object)
        return try OrcaAccountList.parse(OrcaFixtures.encode(object))
    }

    func account(orcaId: String) async throws -> Account? {
        try await vault.accounts(includingRemoved: true).first { $0.orcaAccountId == orcaId }
    }
}

@Suite struct OrcaSyncAccountTests {
    static let idA = OrcaAccountListTests.idA
    static let idB = OrcaAccountListTests.idB

    @Test func aFirstSyncAddsBothAccountsAsOrcaOwnedBesideSystemDefault() async throws {
        let harness = try SyncHarness()
        let changes = await harness.sync.apply(try SyncHarness.list())
        let accounts = try await harness.vault.accounts()
        #expect(accounts.count == 3)
        #expect(accounts.contains { $0.id == Account.systemId && $0.owner == .system })

        let first = try #require(try await harness.account(orcaId: Self.idA))
        #expect(first.owner == .orca)
        #expect(first.label == "user2@example.com")
        #expect(first.email == "user2@example.com")
        #expect(first.orgUuid == "00000000-0000-4000-8000-000000000005")
        #expect(first.orgName == "Example Org 1")
        #expect(first.removedInOrca == false)
        #expect(first.id != Self.idA)
        #expect(first.orcaSyncedAt == harness.clock.now())

        let profile = try #require(try await harness.vault.codeProfile(accountId: first.id))
        #expect(profile.configDir == "\(OrcaAccountListTests.profiles)/\(Self.idA)/home")
        #expect(profile.sharedLinks.isEmpty)
        #expect(profile.status == .ready)

        let second = try #require(try await harness.account(orcaId: Self.idB))
        #expect(changes.contains(.added(first.id)))
        #expect(changes.contains(.added(second.id)))
    }

    @Test func theSameLoginAsSystemDefaultIsItsOwnRow() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try SyncHarness.list())
        // user1@example.com / org …04 is also the System default login in the fixture.
        let twin = try #require(try await harness.account(orcaId: Self.idB))
        #expect(twin.id != Account.systemId)
        #expect(twin.email == "user1@example.com")
        let system = try #require(try await harness.vault.account(id: Account.systemId))
        #expect(system.owner == .system)
    }

    @Test func aChangedEmailOrganisationAndHomeUpdateTheRow() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try SyncHarness.list())
        let before = try #require(try await harness.account(orcaId: Self.idA))
        harness.clock.advance(by: 60)
        let newHome = "\(OrcaAccountListTests.profiles)/moved/home"
        let changes = await harness.sync.apply(try SyncHarness.list {
            OrcaAccountListTests.editFirstAccount(&$0) {
                $0["email"] = "user9@example.com"
                $0["organizationUuid"] = "00000000-0000-4000-8000-000000000009"
                $0["organizationName"] = "Example Org 9"
                $0["home"] = newHome
            }
        })
        let after = try #require(try await harness.account(orcaId: Self.idA))
        #expect(after.id == before.id)
        #expect(after.email == "user9@example.com")
        #expect(after.label == "user9@example.com")
        #expect(after.orgUuid == "00000000-0000-4000-8000-000000000009")
        #expect(after.orgName == "Example Org 9")
        #expect(after.updatedAt == harness.clock.now())
        #expect(try await harness.vault.codeProfile(accountId: after.id)?.configDir == newHome)
        #expect(changes == [.updated(after.id)])
    }

    @Test func aLabelTheUserChangedIsKeptWhenTheEmailChanges() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try SyncHarness.list())
        var renamed = try #require(try await harness.account(orcaId: Self.idA))
        renamed.label = "Work"
        try await harness.vault.save(renamed)
        _ = await harness.sync.apply(try SyncHarness.list {
            OrcaAccountListTests.editFirstAccount(&$0) { $0["email"] = "user9@example.com" }
        })
        #expect(try await harness.account(orcaId: Self.idA)?.label == "Work")
    }

    @Test func anAccountGoneFromOrcaIsHiddenWithHistoryAndShownAgainWhenItReturns() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try SyncHarness.list())
        let account = try #require(try await harness.account(orcaId: Self.idA))
        let event = SwitchEvent(id: "e1", occurredAt: harness.clock.now(), surface: .code, via: .orca,
                                fromAccountId: nil, toAccountId: account.id, result: .succeeded, restarted: 0,
                                keptRunning: 0, error: nil)
        try await harness.vault.append(event)

        let removed = await harness.sync.apply(try SyncHarness.list {
            var accounts = $0[path: ["result", "claude", "accounts"]] as? [[String: Any]] ?? []
            accounts.removeFirst()
            $0[path: ["result", "claude", "accounts"]] = accounts
        })
        #expect(removed.contains(.hidden(account.id)))
        #expect(try await harness.vault.accounts().contains { $0.id == account.id } == false)
        let hidden = try #require(try await harness.vault.account(id: account.id))
        #expect(hidden.removedInOrca)
        #expect(try await harness.vault.codeProfile(accountId: account.id) != nil)
        #expect(try await harness.vault.recentSwitchEvents().map(\.id) == ["e1"])

        let back = await harness.sync.apply(try SyncHarness.list())
        #expect(back.contains(.restored(account.id)))
        #expect(try await harness.vault.account(id: account.id)?.removedInOrca == false)
    }

    @Test func aSyncWithNoChangeWritesNothing() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try SyncHarness.list())
        let before = try await harness.vault.accounts(includingRemoved: true)
        let profiles = try await harness.vault.codeProfiles()
        harness.clock.advance(by: 30)
        let changes = await harness.sync.apply(try SyncHarness.list())
        #expect(changes.isEmpty)
        #expect(try await harness.vault.accounts(includingRemoved: true) == before)
        #expect(try await harness.vault.codeProfiles() == profiles)
    }

    @Test func aHomeAlreadyUsedByAnotherProfileSkipsOnlyThatAccount() async throws {
        let harness = try SyncHarness()
        let now = harness.clock.now()
        let own = Account(id: "own", label: "Own", color: nil, email: nil, accountUuid: nil, orgUuid: nil,
                          orgName: nil, plan: nil, owner: .switchboard, orcaAccountId: nil, removedInOrca: false,
                          createdAt: now, updatedAt: now, orcaSyncedAt: nil)
        try await harness.vault.save(own)
        try await harness.vault.save(CodeProfile(accountId: "own",
                                                 configDir: "\(OrcaAccountListTests.profiles)/\(Self.idA)/home",
                                                 sharedLinks: [], shareHistory: true, status: .ready,
                                                 lastVerifiedAt: nil))
        _ = await harness.sync.apply(try SyncHarness.list())
        #expect(try await harness.account(orcaId: Self.idB) != nil)
        #expect(try await harness.vault.codeProfile(accountId: "own")?.configDir.hasSuffix("\(Self.idA)/home") == true)
    }
}
