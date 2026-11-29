import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct OrcaSyncActiveTests {
    static let idA = OrcaAccountListTests.idA
    static let idB = OrcaAccountListTests.idB

    static func selecting(_ id: String?) throws -> OrcaAccountList {
        try SyncHarness.list {
            $0[path: ["result", "claude", "activeAccountId"]] = id ?? NSNull()
            $0[path: ["result", "claude", "activeAccountIdsByRuntime", "host"]] = id ?? NSNull()
        }
    }

    @Test func theFirstReadIsABaselineThatChangesNothing() async throws {
        let harness = try SyncHarness()
        let changes = await harness.sync.apply(try Self.selecting(Self.idA))
        #expect(!changes.contains { if case .activeChanged = $0 { true } else { false } })
        #expect(!FileManager.default.fileExists(atPath: harness.home.root.pointerFile.path))
        #expect(try await harness.vault.activeState(.code) == nil)
    }

    @Test func aLaterSelectionOfAnOrcaAccountMovesThePointerAndActiveState() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try Self.selecting(nil))
        harness.clock.advance(by: 30)
        let changes = await harness.sync.apply(try Self.selecting(Self.idA))
        let account = try #require(try await harness.account(orcaId: Self.idA))
        let home = "\(OrcaAccountListTests.profiles)/\(Self.idA)/home"
        #expect(Pointer(root: harness.home.root).read() == .profile(URL(fileURLWithPath: home)))
        let state = try #require(try await harness.vault.activeState(.code))
        #expect(state.accountId == account.id)
        #expect(state.changedBy == .orca)
        #expect(state.since == harness.clock.now())
        #expect(changes.contains(.activeChanged(previous: nil, current: account.id)))
    }

    @Test func aLaterSelectionOfSystemDefaultEmptiesThePointer() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try Self.selecting(Self.idA))
        _ = await harness.sync.apply(try Self.selecting(Self.idB))
        let changes = await harness.sync.apply(try Self.selecting(nil))
        #expect(Pointer(root: harness.home.root).read() == .systemDefault)
        let data = try Data(contentsOf: harness.home.root.pointerFile)
        #expect(data.isEmpty)
        #expect(try await harness.vault.activeState(.code)?.accountId == Account.systemId)
        let second = try #require(try await harness.account(orcaId: Self.idB))
        #expect(changes.contains(.activeChanged(previous: second.id, current: Account.systemId)))
    }

    @Test func anUnknownActiveIdChangesNothing() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try Self.selecting(nil))
        let changes = await harness.sync.apply(try Self.selecting("00000000-0000-4000-8000-0000000000ff"))
        #expect(changes.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: harness.home.root.pointerFile.path))
        #expect(try await harness.vault.activeState(.code) == nil)
    }

    @Test func aPointerThatCannotBeWrittenLeavesTheActiveStateAlone() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try Self.selecting(nil))
        // A plain file where the ~/.switchboard folder must be makes the pointer write fail.
        try harness.home.write("blocker", to: ".switchboard")
        let changes = await harness.sync.apply(try Self.selecting(Self.idA))
        #expect(changes.isEmpty)
        #expect(try await harness.vault.activeState(.code) == nil)

        // Retried on the next read once the pointer can be written.
        try FileManager.default.removeItem(at: harness.home.root.switchboardDir)
        let retried = await harness.sync.apply(try Self.selecting(Self.idA))
        let account = try #require(try await harness.account(orcaId: Self.idA))
        #expect(retried.contains(.activeChanged(previous: nil, current: account.id)))
    }

    @Test func anOrcaSelectionEqualToSwitchboardsActiveAccountWritesNothing() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try Self.selecting(nil))
        let account = try #require(try await harness.account(orcaId: Self.idA))
        let since = harness.clock.now()
        try await harness.vault.save(ActiveState(surface: .code, accountId: account.id, since: since,
                                                 changedBy: .switchboard))
        harness.clock.advance(by: 30)
        let changes = await harness.sync.apply(try Self.selecting(Self.idA))
        #expect(changes.isEmpty)
        #expect(try await harness.vault.activeState(.code)?.changedBy == .switchboard)
        #expect(!FileManager.default.fileExists(atPath: harness.home.root.pointerFile.path))
    }

    @Test func aSwitchboardChoiceIsNotUndoneWhileOrcasSelectionStaysTheSame() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try Self.selecting(Self.idA))
        try await harness.vault.save(ActiveState(surface: .code, accountId: Account.systemId,
                                                 since: harness.clock.now(), changedBy: .switchboard))
        let changes = await harness.sync.apply(try Self.selecting(Self.idA))
        #expect(changes.isEmpty)
        #expect(try await harness.vault.activeState(.code)?.accountId == Account.systemId)
    }
}
