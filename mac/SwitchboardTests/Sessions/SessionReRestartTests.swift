import Foundation
import Testing
@testable import SwitchboardShared

private func outcome(_ result: SwitchSessionsResult?) -> RestartOutcome? {
    guard case let .report(report) = result else { return nil }
    return report.outcomes["s1"]
}

@Suite struct SessionReRestartTests {
    private let clock = FakeClock()
    private let signaller: FakeSignaller
    private let terminals = FakeTerminals()
    private let landed: LockedBox<[Task<SwitchSessionsResult, Never>]> = LockedBox([])

    init() { signaller = FakeSignaller(clock: clock) }

    // Lands a switch from inside a fake while the restarter is mid-way, and waits until it has been taken in.
    private func land(_ change: SessionSwitch, on restarter: SessionRestarter) async {
        let task = Task { await restarter.handle(change) }
        landed.mutate { $0.append(task) }
        let taken = await eventually { await restarter.jobTarget(for: "s1") == change.target }
        #expect(taken)
    }

    private func landedOutcomes() async -> [RestartOutcome?] {
        var outcomes: [RestartOutcome?] = []
        for task in landed.value { outcomes.append(outcome(await task.value)) }
        return outcomes
    }

    @Test func aSwitchWhileWaitingForIdleOnlyRetargets() async {
        signaller.add(501)
        let list = SessionList([makeSession(pid: 501, state: .working)])
        let restarter = SessionRestarter(sessions: list.provider, signaller: signaller, terminals: terminals,
                                         clock: clock, root: testRoot)
        let toC = restartSwitch(SessionTarget(configDir: "/profiles/c"))
        list.beforeEach.mutate { hook in
            hook = { call in
                guard call == 2 else { return }
                await land(toC, on: restarter)
                list.update("s1") { $0.state = .idle }
            }
        }

        let first = outcome(await restarter.handle(restartSwitch()))

        #expect(first == .restarted)
        #expect(await landedOutcomes() == [.restarted])
        #expect(signaller.signals == [.interrupt])
        #expect(terminals.calls == [.type("cd '/code/app' && env CLAUDE_CONFIG_DIR='/profiles/c' claude --resume 's1'",
                                          TerminalTab(app: .terminal, tty: "ttys003"))])
    }

    @Test func aSwitchBackToTheSessionsOwnAccountWhileWaitingLeavesIt() async {
        signaller.add(501)
        let list = SessionList([makeSession(pid: 501, state: .working)])
        let restarter = SessionRestarter(sessions: list.provider, signaller: signaller, terminals: terminals,
                                         clock: clock, root: testRoot)
        list.beforeEach.mutate { hook in
            hook = { call in
                guard call == 2 else { return }
                await land(restartSwitch(SessionTarget(configDir: "/profiles/a")), on: restarter)
                list.update("s1") { $0.state = .idle }
            }
        }

        #expect(outcome(await restarter.handle(restartSwitch())) == .alreadyOnTarget)
        #expect(signaller.sent.isEmpty)
        #expect(terminals.calls.isEmpty)
    }

    @Test func aSwitchAfterTheSignalRestartsItAgainOnTheNewTarget() async {
        signaller.add(501)
        let list = SessionList([makeSession(pid: 501)])
        let restarter = SessionRestarter(sessions: list.provider, signaller: signaller, terminals: terminals,
                                         clock: clock, root: testRoot)
        let relaunches = LockedBox(0)
        terminals.onRelaunch.mutate { hook in
            hook = {
                relaunches.mutate { $0 += 1 }
                guard relaunches.value == 1 else { return }
                signaller.add(702)
                list.update("s1") { $0.pid = 702; $0.configDir = .path("/profiles/b") }
                await land(restartSwitch(SessionTarget(configDir: "/profiles/c")), on: restarter)
            }
        }

        let first = outcome(await restarter.handle(restartSwitch()))

        #expect(first == .restarted)
        #expect(await landedOutcomes() == [.restarted])
        #expect(signaller.sent.map(\.pid) == [501, 702])
        #expect(terminals.calls.map { call -> String in
            if case let .type(command, _) = call { return command } else { return "" }
        } == ["cd '/code/app' && env CLAUDE_CONFIG_DIR='/profiles/b' claude --resume 's1'",
              "cd '/code/app' && env CLAUDE_CONFIG_DIR='/profiles/c' claude --resume 's1'"])
    }

    @Test func afterThreeRestartsASessionIsLeftAndReported() async {
        signaller.add(501)
        let list = SessionList([makeSession(pid: 501)])
        let restarter = SessionRestarter(sessions: list.provider, signaller: signaller, terminals: terminals,
                                         clock: clock, root: testRoot)
        let relaunches = LockedBox(Int32(0))
        terminals.onRelaunch.mutate { hook in
            hook = {
                relaunches.mutate { $0 += 1 }
                let count = relaunches.value
                signaller.add(700 + count)
                list.update("s1") { $0.pid = 700 + count }
                await land(restartSwitch(SessionTarget(configDir: "/profiles/t\(count)")), on: restarter)
            }
        }

        let first = outcome(await restarter.handle(restartSwitch()))

        #expect(first == .tooManySwitches)
        #expect(await landedOutcomes() == [.tooManySwitches, .tooManySwitches, .tooManySwitches])
        #expect(signaller.signals.count == 3)
        #expect(terminals.calls.count == 3)
    }

    @Test func twoSwitchesAtOnceStartOneRestartOfASession() async {
        signaller.add(501)
        let list = SessionList([makeSession(pid: 501)])
        let restarter = SessionRestarter(sessions: list.provider, signaller: signaller, terminals: terminals,
                                         clock: clock, root: testRoot)
        terminals.onRelaunch.mutate { hook in
            hook = { list.update("s1") { $0.pid = 702; $0.configDir = .path("/profiles/b") } }
        }

        async let one = restarter.handle(restartSwitch())
        async let two = restarter.handle(restartSwitch())
        let outcomes = [outcome(await one), outcome(await two)]

        #expect(signaller.sent.count == 1)
        #expect(terminals.calls.count == 1)
        #expect(outcomes.contains(.restarted))
        #expect(outcomes.allSatisfy { $0 == .restarted || $0 == .alreadyOnTarget })
    }
}
