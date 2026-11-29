import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct SessionAskTests {
    private let clock = FakeClock()
    private let signaller: FakeSignaller
    private let terminals = FakeTerminals()
    private let restarter: SessionRestarter

    init() {
        signaller = FakeSignaller(clock: clock)
        signaller.add(501)
        let list = SessionList([makeSession(pid: 501), makeSession("orca", pid: 502, place: .orca)])
        restarter = SessionRestarter(sessions: list.provider, signaller: signaller, terminals: terminals, clock: clock,
                                     root: testRoot)
    }

    private func ask() async -> UUID? {
        let change = restartSwitch(mode: .ask)
        guard case let .ask(switchId, sessions, _) = await restarter.handle(change) else { return nil }
        #expect(switchId == change.id)
        #expect(sessions == ["s1"])
        return switchId
    }

    @Test func askingReturnsTheRestartableSessionsAndDoesNothing() async {
        #expect(await ask() != nil)
        #expect(signaller.sent.isEmpty)
        #expect(terminals.calls.isEmpty)
    }

    @Test func aRestartAnswerRestartsThem() async throws {
        let switchId = try #require(await ask())
        let report = await restarter.answer(switchId: switchId, restart: true)

        #expect(report?.outcomes == ["s1": .restarted])
        #expect(signaller.signals == [.interrupt])
        #expect(terminals.calls.count == 1)
    }

    @Test func aKeepAnswerReportsThemKept() async throws {
        let switchId = try #require(await ask())
        let report = await restarter.answer(switchId: switchId, restart: false)

        #expect(report?.outcomes == ["s1": .kept])
        #expect(signaller.sent.isEmpty)
    }

    @Test func anAnswerToAnOlderSwitchDoesNothing() async throws {
        let older = try #require(await ask())
        _ = await restarter.handle(restartSwitch(mode: .keep))

        #expect(await restarter.answer(switchId: older, restart: true) == nil)
        #expect(signaller.sent.isEmpty)
        #expect(terminals.calls.isEmpty)
    }

    @Test func aSecondAnswerDoesNothing() async throws {
        let switchId = try #require(await ask())
        _ = await restarter.answer(switchId: switchId, restart: false)

        #expect(await restarter.answer(switchId: switchId, restart: true) == nil)
        #expect(signaller.sent.isEmpty)
    }
}
