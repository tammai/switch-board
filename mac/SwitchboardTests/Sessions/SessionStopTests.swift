import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct SessionStopTests {
    private let clock = FakeClock()
    private let signaller: FakeSignaller
    private let terminals = FakeTerminals()

    init() { signaller = FakeSignaller(clock: clock) }

    private func stop(_ session: RunningSession, confirmed: Bool = false,
                      reaction: FakeSignaller.Reaction = .exitOnInterrupt) async -> StopOutcome {
        if let pid = session.pid { signaller.add(pid, reaction) }
        let actions = SessionActions(sessions: SessionList([session]).provider, signaller: signaller,
                                     terminals: terminals, clock: clock)
        return await actions.stop(id: session.id, confirmed: confirmed)
    }

    @Test func anIdleSessionStopsGracefullyWithoutAsking() async {
        #expect(await stop(makeSession(pid: 501)) == .stopped)
        #expect(signaller.signals == [.interrupt])
        #expect(terminals.calls.isEmpty)
    }

    @Test(arguments: [makeSession(pid: 501, state: .working), makeSession(pid: 501, state: .needsYou),
                      makeSession("pid-501", pid: 501)])
    func aSessionThatMayBeMidTurnNeedsConfirmation(session: RunningSession) async {
        #expect(await stop(session) == .needsConfirmation)
        #expect(signaller.sent.isEmpty)

        #expect(await stop(session, confirmed: true) == .stopped)
        #expect(signaller.signals == [.interrupt])
    }

    @Test func sigtermFollowsFiveSecondsLater() async {
        #expect(await stop(makeSession(pid: 501), reaction: .exitOnTerminate) == .stopped)
        #expect(signaller.signals == [.interrupt, .terminate])
    }

    @Test func aProcessThatIgnoresBothSignalsIsReportedNeverKilled() async {
        #expect(await stop(makeSession(pid: 501), reaction: .ignore) == .couldNotStop)
        #expect(signaller.signals == [.interrupt, .terminate])
    }

    @Test(arguments: [
        (makeSession(pid: 501, place: .orca), NotTouchedReason.orca),
        (makeSession(pid: 501, agentTeam: true), .agentTeam),
        (makeSession(pid: 501, place: .other, remote: true), .remote),
        (makeSession(pid: 501, place: .unknown), .unknownPlace)
    ])
    func sessionsSwitchboardMustNotTouchAreNeverSignalled(session: RunningSession, reason: NotTouchedReason) async {
        #expect(await stop(session, confirmed: true) == .notTouched(reason))
        #expect(signaller.sent.isEmpty)
    }

    @Test func anUnknownSessionIsNotFound() async {
        let actions = SessionActions(sessions: SessionList([]).provider, signaller: signaller, terminals: terminals,
                                     clock: clock)
        #expect(await actions.stop(id: "s1", confirmed: true) == .notFound)
    }
}
