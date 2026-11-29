import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct RestartPlannerTests {
    private let clock = FakeClock()

    private func restarter(_ list: SessionList, _ signaller: FakeSignaller, _ terminals: FakeTerminals)
        -> SessionRestarter {
        SessionRestarter(sessions: list.provider, signaller: signaller, terminals: terminals, clock: clock,
                         root: testRoot)
    }

    private func report(_ result: SwitchSessionsResult) throws -> SessionSwitchReport {
        guard case let .report(report) = result else { throw Unexpected() }
        return report
    }

    private struct Unexpected: Error {}

    private var untouchable: [RunningSession] {
        [
            makeSession("orca", pid: 601, place: .orca),
            makeSession("team", pid: 602, agentTeam: true),
            makeSession("remote", pid: 603, place: .other, remote: true),
            makeSession("lost", pid: 604, place: .unknown)
        ]
    }

    @Test func newSessionsOnlySignalsAndTypesNothingAndReportsTheOthersKept() async throws {
        let signaller = FakeSignaller(clock: clock)
        let terminals = FakeTerminals()
        let list = SessionList([makeSession("s1", pid: 501), makeSession("pid-502", pid: 502),
                                makeSession("s3", pid: 503, configDir: .path("/profiles/b"))])
        for pid in [Int32(501), 502, 503] { signaller.add(pid) }

        let report = try report(await restarter(list, signaller, terminals).handle(restartSwitch(mode: .keep)))

        #expect(report.outcomes == ["s1": .kept, "pid-502": .kept, "s3": .alreadyOnTarget])
        #expect(signaller.sent.isEmpty)
        #expect(terminals.calls.isEmpty)
    }

    @Test(arguments: [OnSwitch.restart, .keep])
    func orcaAgentTeamsRemoteAndUnknownPlacesAreNeverTouched(mode: OnSwitch) async throws {
        let signaller = FakeSignaller(clock: clock)
        let terminals = FakeTerminals()
        for pid in [Int32(601), 602, 603, 604] { signaller.add(pid) }

        let report = try report(await restarter(SessionList(untouchable), signaller, terminals)
            .handle(restartSwitch(mode: mode)))

        #expect(report.outcomes == ["orca": .notTouched(.orca), "team": .notTouched(.agentTeam),
                                    "remote": .notTouched(.remote), "lost": .notTouched(.unknownPlace)])
        #expect(signaller.sent.isEmpty)
        #expect(terminals.calls.isEmpty)
    }

    @Test func askingNeverOffersSessionsThatMustNotBeTouched() async {
        let result = await restarter(SessionList(untouchable), FakeSignaller(clock: clock), FakeTerminals())
            .handle(restartSwitch(mode: .ask))

        guard case let .ask(_, sessions, _) = result else { Issue.record("expected a question"); return }
        #expect(sessions.isEmpty)
    }

    @Test(arguments: [OnSwitch.restart, .keep, .ask])
    func vsCodeSessionsAskForAReloadInEveryMode(mode: OnSwitch) async {
        let signaller = FakeSignaller(clock: clock)
        signaller.add(501)
        let result = await restarter(SessionList([makeSession("code", pid: 501, place: .vscode)]), signaller,
                                     FakeTerminals()).handle(restartSwitch(mode: mode))

        switch result {
        case let .report(report):
            #expect(report.reloadVSCode)
            #expect(report.outcomes == ["code": .notTouched(.vscode)])
        case let .ask(_, sessions, reloadVSCode):
            #expect(reloadVSCode)
            #expect(sessions.isEmpty)
        }
        #expect(signaller.sent.isEmpty)
    }

    @Test func scanOnlySessionsCantBeRestartedAndEndedOnesAreNotReported() async throws {
        let signaller = FakeSignaller(clock: clock)
        signaller.add(502)
        let list = SessionList([makeSession("pid-502", pid: 502),
                                makeSession("gone", pid: 503, state: .endedUnexpectedly)])

        let report = try report(await restarter(list, signaller, FakeTerminals()).handle(restartSwitch()))

        #expect(report.outcomes == ["pid-502": .notTouched(.noHooks)])
        #expect(!report.reloadVSCode)
        #expect(signaller.sent.isEmpty)
    }

    @Test func aSessionAlreadyOnTheTargetIsLeft() async throws {
        let signaller = FakeSignaller(clock: clock)
        signaller.add(501)
        signaller.add(502)
        let list = SessionList([makeSession("b", pid: 501, configDir: .path("/profiles/b/")),
                                makeSession("sys", pid: 502, configDir: .systemDefault)])

        let toB = try report(await restarter(list, signaller, FakeTerminals()).handle(restartSwitch()))
        #expect(toB.outcomes["b"] == .alreadyOnTarget)

        let toSystem = try report(await restarter(list, FakeSignaller(clock: clock), FakeTerminals())
            .handle(restartSwitch(.systemDefault, mode: .keep)))
        #expect(toSystem.outcomes["sys"] == .alreadyOnTarget)
        #expect(toSystem.outcomes["b"] == .kept)
    }
}
