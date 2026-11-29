import Darwin
import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct SessionRestartTests {
    private let clock = FakeClock()
    private let signaller: FakeSignaller
    private let terminals = FakeTerminals()

    init() { signaller = FakeSignaller(clock: clock) }

    private func restart(_ list: SessionList, _ change: SessionSwitch = restartSwitch()) async -> RestartOutcome? {
        let restarter = SessionRestarter(sessions: list.provider, signaller: signaller, terminals: terminals,
                                         clock: clock, root: testRoot)
        guard case let .report(report) = await restarter.handle(change) else { return nil }
        return report.outcomes["s1"]
    }

    @Test func anIdleSessionGetsSIGINTThenResumesOnTheTargetInItsOwnTab() async {
        signaller.add(501)
        let outcome = await restart(SessionList([makeSession(pid: 501)]))

        #expect(outcome == .restarted)
        #expect(signaller.sent.map(\.pid) == [501])
        #expect(signaller.signals == [.interrupt])
        #expect(terminals.calls == [.type("cd '/code/app' && env CLAUDE_CONFIG_DIR='/profiles/b' claude --resume 's1'",
                                          TerminalTab(app: .terminal, tty: "ttys003"))])
    }

    @Test func anITermSessionResumesInItsITermTab() async {
        signaller.add(501)
        _ = await restart(SessionList([makeSession(pid: 501, place: .iterm, tty: "ttys011")]))

        #expect(terminals.calls.count == 1)
        guard case let .type(_, tab) = terminals.calls.first else { Issue.record("not typed into a tab"); return }
        #expect(tab == TerminalTab(app: .iterm, tty: "ttys011"))
    }

    @Test func anotherTerminalResumesInANewWindow() async {
        signaller.add(501)
        let outcome = await restart(SessionList([makeSession(pid: 501, place: .other)]))

        #expect(outcome == .restarted)
        let command = "cd '/code/app' && env CLAUDE_CONFIG_DIR='/profiles/b' claude --resume 's1'"
        #expect(terminals.calls == [.openWindow(command)])
    }

    @Test func systemDefaultUnsetsTheVariable() async {
        signaller.add(501)
        _ = await restart(SessionList([makeSession(pid: 501)]), restartSwitch(.systemDefault))

        #expect(terminals.calls.first == .type("cd '/code/app' && env -u CLAUDE_CONFIG_DIR claude --resume 's1'",
                                               TerminalTab(app: .terminal, tty: "ttys003")))
    }

    @Test func itWaitsUntilTheSessionIsIdleBeforeSignalling() async {
        signaller.add(501)
        let list = SessionList([makeSession(pid: 501, state: .working)])
        let start = clock.now()
        let clock = clock
        list.beforeEach.mutate { hook in
            hook = { _ in
                if clock.now().timeIntervalSince(start) >= 30 { list.update("s1") { $0.state = .idle } }
            }
        }

        let outcome = await restart(list)

        #expect(outcome == .restarted)
        let signalledAt = try? #require(signaller.sent.first?.time)
        #expect((signalledAt?.timeIntervalSince(start) ?? 0) >= 30)
        #expect((signalledAt?.timeIntervalSince(start) ?? 99) <= 31)
    }

    @Test(arguments: [SessionState.working, .needsYou])
    func aSessionStillBusyAfterMaxWaitIsLeftRunningAndReported(state: SessionState) async {
        signaller.add(501)
        let start = clock.now()
        let outcome = await restart(SessionList([makeSession(pid: 501, state: state)]))

        #expect(outcome == .stillBusy)
        #expect(signaller.sent.isEmpty)
        #expect(terminals.calls.isEmpty)
        #expect(clock.now().timeIntervalSince(start) >= 120)
        #expect(clock.now().timeIntervalSince(start) < 121)
    }

    @Test func sigtermFollowsFiveSecondsLaterAndNothingHarder() async {
        signaller.add(501, .exitOnTerminate)
        let outcome = await restart(SessionList([makeSession(pid: 501)]))

        #expect(outcome == .restarted)
        #expect(signaller.signals == [.interrupt, .terminate])
        let gap = signaller.sent[1].time.timeIntervalSince(signaller.sent[0].time)
        #expect(gap >= 5 && gap < 6)
    }

    @Test func aProcessThatIgnoresBothSignalsIsReportedAndNotRelaunched() async {
        signaller.add(501, .ignore)
        let outcome = await restart(SessionList([makeSession(pid: 501)]))

        #expect(outcome == .couldNotStop)
        #expect(signaller.signals == [.interrupt, .terminate])
        #expect(terminals.calls.isEmpty)
    }

    @Test func onlySIGINTAndSIGTERMExist() {
        #expect(GracefulSignal.allCases.map(\.signalNumber) == [SIGINT, SIGTERM])
    }

    @Test func aSessionThatEndsWhileWaitingIsReportedEnded() async {
        signaller.add(501)
        let list = SessionList([makeSession(pid: 501, state: .working)])
        list.beforeEach.mutate { hook in hook = { call in if call > 3 { list.rows.mutate { $0 = [] } } } }

        #expect(await restart(list) == .ended)
        #expect(signaller.sent.isEmpty)
    }

    @Test(arguments: ["/code/a\nrm -rf ~", "/code/a\rb", "/code/\u{7f}"])
    func aFolderWithAControlCharacterIsRefusedBeforeAnySignal(folder: String) async {
        signaller.add(501)
        let outcome = await restart(SessionList([makeSession(pid: 501, cwd: folder)]))

        #expect(outcome == .unsafeCommand)
        #expect(signaller.sent.isEmpty)
        #expect(terminals.calls.isEmpty)
    }

    @Test func aTargetWithAControlCharacterIsRefusedBeforeAnySignal() async {
        signaller.add(501)
        let outcome = await restart(SessionList([makeSession(pid: 501)]),
                                    restartSwitch(SessionTarget(configDir: "/profiles/b\nx")))

        #expect(outcome == .unsafeCommand)
        #expect(signaller.sent.isEmpty)
    }

    @Test func aTabThatCantBeFoundIsReportedAsARelaunchFailure() async {
        signaller.add(501)
        terminals.result.mutate { $0 = .notFound }

        #expect(await restart(SessionList([makeSession(pid: 501)])) == .relaunchFailed)
    }

    @Test func theCurrentPidIsSignalledWhenTheSessionWasRelaunchedMeanwhile() async {
        signaller.add(777)
        let list = SessionList([makeSession(pid: 501)])
        list.beforeEach.mutate { hook in hook = { _ in list.update("s1") { $0.pid = 777 } } }

        #expect(await restart(list) == .restarted)
        #expect(signaller.sent.map(\.pid) == [777])
    }
}
