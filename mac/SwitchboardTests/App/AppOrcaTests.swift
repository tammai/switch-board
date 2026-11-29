import Foundation
import Testing
@testable import SwitchboardShared

// Contract A1.1, A4.1 and K3.4: the launch steps and the Orca loop follow F6's rules for the composition root.
@MainActor
@Suite struct AppOrcaTests {
    @Test func launchRepairsThePointerToTheStoredActiveAccount() async throws {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)
        let dir = try await harness.addAccount("acc-b", label: "Personal")
        try await harness.vault.save(ActiveState(surface: .code, accountId: "acc-b", since: harness.clock.now(),
                                                 changedBy: .switchboard))
        harness.model.shutdown()

        let relaunched = try AppHarness(home: harness.home)
        await relaunched.model.launch(startLoops: false)

        #expect(Pointer(root: harness.home.root).read() == .profile(dir.standardizedFileURL))
    }

    @Test func withOrcaRunningLaunchReconcilesAndOrcaIsReadOnlyThroughTheProvider() async throws {
        let harness = try AppHarness(orca: .running)
        try harness.answerOrcaList(selecting: AppHarness.orcaA)

        await harness.model.launch(startLoops: false)

        let active = try await harness.vault.activeState(.code)
        let accounts = try await harness.vault.accounts()
        let orcaA = try #require(accounts.first { $0.orcaAccountId == AppHarness.orcaA })
        #expect(active?.accountId == orcaA.id)
        #expect(active?.changedBy == .orca)
        let backend = try #require(harness.orca).backend()
        await #expect(throws: OrcaSyncError.ownedByCodeProvider) {
            _ = try await harness.services.orcaSync.sync(using: backend)
        }
    }

    @Test func aReconcileThatCouldNotReadIsRetriedOnTheNextTick() async throws {
        let harness = try AppHarness(orca: .running)
        try harness.answerOrcaList(selecting: AppHarness.orcaA, exit: 1)
        await harness.model.launch(startLoops: false)
        #expect(try await harness.vault.activeState(.code) == nil)

        try harness.answerOrcaList(selecting: AppHarness.orcaA)
        await harness.model.tickOrca()

        let accounts = try await harness.vault.accounts()
        let orcaA = try #require(accounts.first { $0.orcaAccountId == AppHarness.orcaA })
        #expect(try await harness.vault.activeState(.code)?.accountId == orcaA.id)
    }

    @Test func orcaSeenStartingAfterLaunchGetsThePendingChangePushedOnce() async throws {
        let harness = try AppHarness(orca: .notRunning)
        try harness.answerOrcaList(selecting: AppHarness.orcaA)
        await harness.model.launch(startLoops: false)
        try await harness.storePendingNativeSwitch(to: Account.systemId)
        await harness.model.tickOrca()
        #expect(harness.orcaSelectCalls.isEmpty)

        try harness.setOrca(running: true)
        await harness.model.tickOrca()
        await harness.model.tickOrca()

        #expect(harness.orcaSelectCalls == ["account select --agent claude --account system --json"])
    }
}

/// A clock whose sleeps wait until the test releases them; `now()` stands still.
final class GatedClock: WallClock, @unchecked Sendable {
    private let sleepers = LockedBox<[CheckedContinuation<Void, Never>]>([])

    func now() -> Date { Date(timeIntervalSince1970: 1_764_400_000) }

    func sleep(seconds: Double) async throws {
        await withCheckedContinuation { continuation in sleepers.mutate { $0.append(continuation) } }
    }

    var waiting: Int { sleepers.value.count }

    func release() {
        var released: [CheckedContinuation<Void, Never>] = []
        sleepers.mutate { released = $0; $0 = [] }
        for continuation in released { continuation.resume() }
    }
}

// Contract K1.10: a debounced Orca sync through the provider's queue, usable after the claim.
@Suite struct TriggerOrcaSyncTests {
    private func listCalls(_ orca: FakeOrca) -> Int {
        orca.calls.filter { $0 == "account list --json" }.count
    }

    @Test func triggersWithinTheWaitReadOrcaOnceThroughTheQueue() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("status", fixture: "status.json")
        let clock = GatedClock()
        let vault = try Vault.inMemory()
        let profiles = ProfileManager(root: home.root, vault: vault, keychain: FakeKeychain(),
                                      environment: ["USER": "someone"], clock: clock)
        let provider = CodeProvider(root: home.root, vault: vault, resolver: orca.resolver(), profiles: profiles,
                                    clock: clock)
        let sync = OrcaSync(vault: vault, pointer: Pointer(root: home.root), clock: clock)
        let rig = try AppHarnessListWriter(home: home, orca: orca)
        try rig.answer(selecting: AppHarness.orcaA)
        _ = await provider.syncOrca(sync: sync)
        let before = listCalls(orca)

        let first = await provider.triggerOrcaSync(sync: sync)
        let second = await provider.triggerOrcaSync(sync: sync)
        let third = await provider.triggerOrcaSync(sync: sync)
        #expect(await eventually { clock.waiting == 1 })
        try rig.answer(selecting: AppHarness.orcaB)
        clock.release()
        await first.value
        await second.value
        await third.value

        #expect(listCalls(orca) == before + 1)
        let accounts = try await vault.accounts()
        let orcaB = try #require(accounts.first { $0.orcaAccountId == AppHarness.orcaB })
        #expect(try await vault.activeState(.code)?.accountId == orcaB.id)
    }

    @Test func aTriggerWhenOrcaDoesNotRunReadsNothing() async throws {
        let harness = try ProviderHarness(orcaInstalled: true)
        let orca = try #require(harness.orca)

        await harness.provider.triggerOrcaSync(sync: harness.sync).value

        #expect(listCalls(orca) == 0)
    }
}

/// Writes Orca's account list answer for a fake `orca` in `home`, homes inside the temp home.
struct AppHarnessListWriter {
    let home: TempHome
    let orca: FakeOrca

    func answer(selecting orcaId: String?, exit: Int32 = 0) throws {
        var object = try OrcaFixtures.object("account-list.json")
        var result = object["result"] as? [String: Any] ?? [:]
        var claude = result["claude"] as? [String: Any] ?? [:]
        claude["accounts"] = (claude["accounts"] as? [[String: Any]] ?? []).map { entry -> [String: Any] in
            var entry = entry
            let dir = home.url.appendingPathComponent("orca-profiles/\(entry["id"] as? String ?? "")/home")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            entry["home"] = dir.path
            return entry
        }
        let selection: Any = orcaId ?? NSNull()
        claude["activeAccountId"] = selection
        claude["activeAccountIdsByRuntime"] = ["host": selection, "wsl": [String: Any]()]
        claude["systemDefaultHome"] = home.root.claudeDefaultDir.path
        result["claude"] = claude
        object["result"] = result
        try orca.answer("account-list", try OrcaFixtures.encode(object), exit: exit)
    }
}
