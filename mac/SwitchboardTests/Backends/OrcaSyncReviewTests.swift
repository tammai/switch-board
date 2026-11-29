import Foundation
import Testing
@testable import SwitchboardShared

/// Review round 1: concurrent syncs, unknown selection shapes, the pointer and the active state staying in step.
@Suite struct OrcaSyncReviewTests {
    static let idA = OrcaAccountListTests.idA
    static let idB = OrcaAccountListTests.idB

    // MARK: H1 one sync at a time

    @Test func concurrentAppliesAddEachOrcaAccountOnce() async throws {
        let harness = try SyncHarness()
        let list = try SyncHarness.list()
        async let first = harness.sync.apply(list)
        async let second = harness.sync.apply(list)
        async let third = harness.sync.apply(list)
        _ = await (first, second, third)
        let orcaRows = try await harness.vault.accounts(includingRemoved: true).filter { $0.owner == .orca }
        #expect(orcaRows.count == 2)
        #expect(Set(orcaRows.compactMap(\.orcaAccountId)) == [Self.idA, Self.idB])
        for row in orcaRows { #expect(try await harness.vault.codeProfile(accountId: row.id) != nil) }
    }

    @Test func aTriggerDuringPollingDoesNotOverlapTheRunningSync() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("account-list", fixture: "account-list.json")
        let vault = try Vault.inMemory()
        let sync = OrcaSync(vault: vault, pointer: Pointer(root: home.root), clock: SystemClock(), debounceSeconds: 0)
        let backend = orca.backend()
        async let polled = try sync.sync(using: backend)
        async let triggered: Void = sync.trigger(using: backend).value
        _ = try await (polled, triggered)
        #expect(try await vault.accounts(includingRemoved: true).filter { $0.owner == .orca }.count == 2)
    }

    // MARK: H2 unknown selection

    static func withoutSelectionKeys(_ object: inout [String: Any]) {
        object[path: ["result", "claude", "activeAccountId"]] = nil
        object[path: ["result", "claude", "activeAccountIdsByRuntime"]] = nil
    }

    @Test func aListWithoutSelectionKeysHasAnUnknownSelection() throws {
        let list = try SyncHarness.list("account-list.json", Self.withoutSelectionKeys)
        #expect(list.selection == .unknown)
        #expect(try SyncHarness.list().selection == .systemDefault)
        #expect(try SyncHarness.list("account-list.profile-active.synthetic.json").selection == .account(Self.idA))
    }

    @Test func aByRuntimeObjectWithoutHostFallsBackToActiveAccountId() throws {
        let list = try SyncHarness.list {
            $0[path: ["result", "claude", "activeAccountIdsByRuntime"]] = ["wsl": [:] as [String: Any]]
            $0[path: ["result", "claude", "activeAccountId"]] = Self.idB
        }
        #expect(list.selection == .account(Self.idB))
    }

    @Test func anUnknownSelectionNeverMovesThePointer() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try OrcaSyncActiveTests.selecting(Self.idA))
        let changes = await harness.sync.apply(try SyncHarness.list("account-list.json", Self.withoutSelectionKeys))
        #expect(changes.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: harness.home.root.pointerFile.path))
        // The baseline is kept: the next known selection that differs from it is applied.
        let next = await harness.sync.apply(try OrcaSyncActiveTests.selecting(nil))
        #expect(next.contains(.activeChanged(previous: nil, current: Account.systemId)))
    }

    @Test func anUnknownFirstReadIsNoBaseline() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try SyncHarness.list("account-list.json", Self.withoutSelectionKeys))
        let changes = await harness.sync.apply(try OrcaSyncActiveTests.selecting(Self.idA))
        #expect(!changes.contains { if case .activeChanged = $0 { true } else { false } })
    }

    // MARK: M1 pointer and active state together

    @Test func aFailedActiveStateSaveIsRetriedOnTheNextRead() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try OrcaSyncActiveTests.selecting(nil))
        let target = try #require(try await harness.account(orcaId: Self.idA))
        await harness.sync.failActiveStateSavesForTesting(true)
        let failed = await harness.sync.apply(try OrcaSyncActiveTests.selecting(Self.idA))
        #expect(!failed.contains { if case .activeChanged = $0 { true } else { false } })
        await harness.sync.failActiveStateSavesForTesting(false)
        let retried = await harness.sync.apply(try OrcaSyncActiveTests.selecting(Self.idA))
        #expect(retried.contains(.activeChanged(previous: nil, current: target.id)))
        #expect(try await harness.vault.activeState(.code)?.accountId == target.id)
    }

    // MARK: L3 the pointer follows the active account's home

    @Test func aMovedHomeOfTheActiveAccountMovesThePointer() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try OrcaSyncActiveTests.selecting(nil))
        _ = await harness.sync.apply(try OrcaSyncActiveTests.selecting(Self.idA))
        let newHome = "\(OrcaAccountListTests.profiles)/moved/home"
        _ = await harness.sync.apply(try SyncHarness.list {
            $0[path: ["result", "claude", "activeAccountId"]] = Self.idA
            $0[path: ["result", "claude", "activeAccountIdsByRuntime", "host"]] = Self.idA
            OrcaAccountListTests.editFirstAccount(&$0) { $0["home"] = newHome }
        })
        #expect(Pointer(root: harness.home.root).read() == .profile(URL(fileURLWithPath: newHome)))
    }

    @Test func aMovedHomeOfAnInactiveAccountLeavesThePointer() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try OrcaSyncActiveTests.selecting(nil))
        _ = await harness.sync.apply(try OrcaSyncActiveTests.selecting(Self.idA))
        let before = Pointer(root: harness.home.root).read()
        _ = await harness.sync.apply(try SyncHarness.list {
            $0[path: ["result", "claude", "activeAccountId"]] = Self.idA
            $0[path: ["result", "claude", "activeAccountIdsByRuntime", "host"]] = Self.idA
            var accounts = $0[path: ["result", "claude", "accounts"]] as? [[String: Any]] ?? []
            accounts[1]["home"] = "\(OrcaAccountListTests.profiles)/elsewhere/home"
            $0[path: ["result", "claude", "accounts"]] = accounts
        })
        #expect(Pointer(root: harness.home.root).read() == before)
    }

    // MARK: L2 one log line per unknown selection

    @Test func anUnknownSelectedIdIsLoggedOnce() async throws {
        let sink = LogSink()
        let harness = try SyncHarness(log: sink.log)
        _ = await harness.sync.apply(try OrcaSyncActiveTests.selecting(nil))
        let stranger = "00000000-0000-4000-8000-0000000000ff"
        for _ in 0..<3 { _ = await harness.sync.apply(try OrcaSyncActiveTests.selecting(stranger)) }
        #expect(sink.lines.filter { $0.contains(stranger) }.count == 1)
    }

    // MARK: S-03 home spellings

    @Test(arguments: ["/Users/fakeuser/a/../b/home", "/Users/fakeuser/./home", "/Users/fakeuser/.."])
    func aHomeWithDotSegmentsIsUnparsable(_ home: String) throws {
        #expect(throws: OrcaError.unparsable) {
            _ = try SyncHarness.list { OrcaAccountListTests.editFirstAccount(&$0) { $0["home"] = home } }
        }
    }

    @Test func aHomeIsStoredInOneSpelling() throws {
        let list = try SyncHarness.list {
            OrcaAccountListTests.editFirstAccount(&$0) { $0["home"] = "/Users/fakeuser//orca/home/" }
        }
        #expect(list.accounts.first?.home == "/Users/fakeuser/orca/home")
    }
}
