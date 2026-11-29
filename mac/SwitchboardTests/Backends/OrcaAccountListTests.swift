import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct OrcaAccountListTests {
    static let idA = "00000000-0000-4000-8000-000000000003"
    static let idB = "00000000-0000-4000-8000-000000000002"
    static let profiles = "/Users/fakeuser/Library/Application Support/orca/claude-profiles"

    @Test func theFixtureParsesWithBothAccountsAndSystemDefaultSelected() throws {
        let list = try OrcaAccountList.parse(OrcaFixtures.data("account-list.json"))
        #expect(list.accounts.map(\.id) == [Self.idA, Self.idB])
        let first = try #require(list.accounts.first)
        #expect(first.email == "user2@example.com")
        #expect(first.organizationUuid == "00000000-0000-4000-8000-000000000005")
        #expect(first.organizationName == "Example Org 1")
        #expect(first.home == "\(Self.profiles)/\(Self.idA)/home")
        #expect(list.activeAccountId == nil)
    }

    @Test func theProfileActiveFixtureSelectsTheFirstAccount() throws {
        let list = try OrcaAccountList.parse(OrcaFixtures.data("account-list.profile-active.synthetic.json"))
        #expect(list.activeAccountId == Self.idA)
    }

    @Test func theHostSelectionWinsOverActiveAccountId() throws {
        var object = try OrcaFixtures.object("account-list.json")
        object[path: ["result", "claude", "activeAccountId"]] = Self.idB
        object[path: ["result", "claude", "activeAccountIdsByRuntime", "host"]] = Self.idA
        #expect(try OrcaAccountList.parse(OrcaFixtures.encode(object)).activeAccountId == Self.idA)
    }

    @Test func theAgentFilteredListWithoutUsageIsNotTheShapeSyncReads() throws {
        // `--agent claude` drops the `claude` wrapper and usage; sync reads the unfiltered list only.
        #expect(throws: OrcaError.unparsable) {
            try OrcaAccountList.parse(OrcaFixtures.data("account-list.agent-claude.json"))
        }
    }

    static let brokenLists: [(String, @Sendable (inout [String: Any]) -> Void)] = [
        ("missing claude", { $0[path: ["result", "claude"]] = nil }),
        ("missing accounts", { $0[path: ["result", "claude", "accounts"]] = nil }),
        ("accounts not an array", { $0[path: ["result", "claude", "accounts"]] = "none" }),
        ("ok false", { $0["ok"] = false }),
        ("relative home", { Self.editFirstAccount(&$0) { $0["home"] = "claude-profiles/x/home" } }),
        ("multi-line home", { Self.editFirstAccount(&$0) { $0["home"] = "/Users/fakeuser/a\n/etc" } }),
        ("CR in home", { Self.editFirstAccount(&$0) { $0["home"] = "/Users/fakeuser/a\r" } }),
        ("missing id", { Self.editFirstAccount(&$0) { $0["id"] = nil } }),
        ("numeric id", { Self.editFirstAccount(&$0) { $0["id"] = 7 } }),
        ("missing email", { Self.editFirstAccount(&$0) { $0["email"] = nil } }),
        ("mistyped active id", { $0[path: ["result", "claude", "activeAccountId"]] = 3 })
    ]

    static func editFirstAccount(_ object: inout [String: Any], _ edit: (inout [String: Any]) -> Void) {
        var accounts = object[path: ["result", "claude", "accounts"]] as? [[String: Any]] ?? []
        edit(&accounts[0])
        object[path: ["result", "claude", "accounts"]] = accounts
    }

    @Test(arguments: 0..<brokenLists.count)
    func aBrokenListIsUnparsable(_ index: Int) throws {
        let (name, edit) = Self.brokenLists[index]
        var object = try OrcaFixtures.object("account-list.json")
        edit(&object)
        let data = try OrcaFixtures.encode(object)
        #expect(throws: OrcaError.unparsable, "\(name)") { try OrcaAccountList.parse(data) }
    }

    @Test func aBrokenListAppliesNothingThroughSync() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        let vault = try Vault.inMemory()
        let sync = OrcaSync(vault: vault, pointer: Pointer(root: home.root), clock: FakeClock())
        try orca.answer("account-list", fixture: "account-list.json")
        _ = try await sync.sync(using: orca.backend())
        let before = try await vault.accounts(includingRemoved: true)
        #expect(before.count == 3)

        var object = try OrcaFixtures.object("account-list.json")
        Self.editFirstAccount(&object) { $0["home"] = "relative" }
        try orca.answer("account-list", OrcaFixtures.encode(object))
        await #expect(throws: OrcaError.unparsable) { _ = try await sync.sync(using: orca.backend()) }
        #expect(try await vault.accounts(includingRemoved: true) == before)
    }

    @Test func anUnparsableUsageSectionStillParsesTheAccounts() throws {
        var object = try OrcaFixtures.object("account-list.json")
        object[path: ["result", "rateLimits"]] = "unavailable"
        let list = try OrcaAccountList.parse(OrcaFixtures.encode(object))
        #expect(list.accounts.count == 2)
    }
}
