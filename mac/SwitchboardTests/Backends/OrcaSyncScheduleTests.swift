import Foundation
import Testing
@testable import SwitchboardShared

/// Records each sleep and ends the loop (by throwing) after `limit` sleeps.
final class CountingClock: WallClock, @unchecked Sendable {
    private let sleeps = LockedBox<[Double]>([])
    private let limit: Int

    init(limit: Int) { self.limit = limit }

    var recordedSleeps: [Double] { sleeps.value }

    func now() -> Date { Date(timeIntervalSince1970: 1_795_960_000) }

    func sleep(seconds: Double) async throws {
        sleeps.mutate { $0.append(seconds) }
        if sleeps.value.count >= limit { throw CancellationError() }
    }
}

@Suite struct OrcaSyncScheduleTests {
    @Test func theDefaultDebounceIsTwoSeconds() {
        #expect(OrcaSync.defaultDebounceSeconds == 2)
    }

    @Test func triggersWithinTheDebounceWindowReadTheListOnce() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("account-list", fixture: "account-list.json")
        let sync = OrcaSync(vault: try Vault.inMemory(), pointer: Pointer(root: home.root), clock: SystemClock(),
                            debounceSeconds: 0.5)
        let backend = orca.backend()
        let started = ContinuousClock.now
        var tasks: [Task<Void, Never>] = []
        for _ in 0..<5 { tasks.append(await sync.trigger(using: backend)) }
        for task in tasks { await task.value }
        #expect(ContinuousClock.now - started >= .milliseconds(500))
        #expect(orca.calls == ["account list --json"])

        await sync.trigger(using: backend).value
        #expect(orca.calls.count == 2, "a trigger after the window reads again")
    }

    @Test func pollingReadsTheListEveryInterval() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("account-list", fixture: "account-list.json")
        let clock = CountingClock(limit: 3)
        let sync = OrcaSync(vault: try Vault.inMemory(), pointer: Pointer(root: home.root), clock: clock)
        await sync.poll(using: orca.backend(), intervalSeconds: 30)
        #expect(orca.calls == Array(repeating: "account list --json", count: 3))
        #expect(clock.recordedSleeps == [30, 30, 30])
    }

    @Test func pollingKeepsGoingWhenAReadFails() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("account-list", Data("not json".utf8))
        let clock = CountingClock(limit: 2)
        let sync = OrcaSync(vault: try Vault.inMemory(), pointer: Pointer(root: home.root), clock: clock)
        await sync.poll(using: orca.backend(), intervalSeconds: 30)
        #expect(orca.calls.count == 2)
    }

    @Test(arguments: ["0.1", "1.4.281", "99.0.0"])
    func theRPCGateIsOffForEveryVersion(_ text: String) throws {
        let version = try #require(OrcaVersion(text))
        #expect(OrcaRPC.isAvailable(version: version) == false)
    }
}
