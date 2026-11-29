import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct SessionMoveTests {
    private let clock = FakeClock()
    private let signaller: FakeSignaller
    private let terminals = FakeTerminals()

    init() { signaller = FakeSignaller(clock: clock) }

    private func move(_ rows: [RunningSession], _ id: String = "s1", to target: SessionTarget = profileB)
        async -> RestartOutcome {
        for row in rows { if let pid = row.pid { signaller.add(pid) } }
        let restarter = SessionRestarter(sessions: SessionList(rows).provider, signaller: signaller,
                                         terminals: terminals, clock: clock, root: testRoot)
        return await restarter.move(sessionId: id, to: target, maxWait: 120)
    }

    @Test func aMoveRestartsOneSessionOnTheGivenAccountAndLeavesThePointerAlone() async throws {
        let home = try TempHome()
        try home.write("/profiles/a", to: ".switchboard/active-claude-config-dir")
        let outcome = await move([makeSession(pid: 501), makeSession("s2", pid: 502)])

        #expect(outcome == .restarted)
        #expect(signaller.sent.map(\.pid) == [501])
        #expect(terminals.calls == [.type("cd '/code/app' && env CLAUDE_CONFIG_DIR='/profiles/b' claude --resume 's1'",
                                          TerminalTab(app: .terminal, tty: "ttys003"))])
        let pointer = try String(contentsOf: home.root.pointerFile, encoding: .utf8)
        #expect(pointer == "/profiles/a")
    }

    @Test func anOrcaSessionAnswersSwitchInOrca() async {
        #expect(await move([makeSession(pid: 501, place: .orca)]) == .notTouched(.orca))
        #expect(signaller.sent.isEmpty)
    }

    @Test(arguments: [
        (makeSession(pid: 501, agentTeam: true), NotTouchedReason.agentTeam),
        (makeSession(pid: 501, place: .other, remote: true), .remote),
        (makeSession(pid: 501, place: .vscode), .vscode),
        (makeSession(pid: 501, place: .unknown), .unknownPlace)
    ])
    func sessionsThatCantBeMovedAreRefused(session: RunningSession, reason: NotTouchedReason) async {
        #expect(await move([session]) == .notTouched(reason))
        #expect(signaller.sent.isEmpty)
        #expect(terminals.calls.isEmpty)
    }

    @Test func aScanOnlySessionCantBeMoved() async {
        #expect(await move([makeSession("pid-501", pid: 501)], "pid-501") == .notTouched(.noHooks))
        #expect(signaller.sent.isEmpty)
    }

    @Test func aSessionAlreadyOnTheAccountIsLeft() async {
        #expect(await move([makeSession(pid: 501)], to: SessionTarget(configDir: "/profiles/a")) == .alreadyOnTarget)
        #expect(signaller.sent.isEmpty)
    }

    @Test func anUnknownSessionIsNotFound() async {
        #expect(await move([makeSession(pid: 501)], "nope") == .notFound)
    }

    @Test func aBusySessionIsMovedOnlyBetweenTurns() async {
        #expect(await move([makeSession(pid: 501, state: .working)]) == .stillBusy)
        #expect(signaller.sent.isEmpty)
    }
}
