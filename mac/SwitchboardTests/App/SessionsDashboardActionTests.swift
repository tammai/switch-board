import Foundation
import Testing
@testable import SwitchboardShared

// Contract D4.3: Stop, with confirmation for anything that may be mid-turn; never SIGKILL.
@MainActor
@Suite struct SessionsStopTests {
    @Test func anIdleSessionStopsAtOnce() async {
        let rig = DashboardRig([session()])
        await rig.dashboard.stop(["s1"])
        #expect(rig.signaller.signals == [.interrupt])
        #expect(rig.dashboard.stopQuestion == nil)
        #expect(rig.dashboard.notice == "Stopped 1.")
    }

    @Test(arguments: [SessionState.working, .needsYou])
    func aSessionThatMayBeMidTurnIsStoppedOnlyAfterConfirmation(state: SessionState) async {
        let rig = DashboardRig([session(state: state)])
        await rig.dashboard.stop(["s1"])
        #expect(rig.dashboard.stopQuestion?.title == "Stop app?")
        #expect(rig.dashboard.stopQuestion?.message == "It may be in the middle of a turn.")
        #expect(rig.signaller.sent.isEmpty)

        await rig.dashboard.confirmStop()
        #expect(rig.signaller.signals == [.interrupt])
        #expect(rig.dashboard.stopQuestion == nil)
        #expect(rig.dashboard.notice == "Stopped 1.")
    }

    @Test func aScanOnlySessionAsksFirst() async {
        let rig = DashboardRig([session("pid-501")])
        await rig.dashboard.stop(["pid-501"])
        #expect(rig.dashboard.stopQuestion != nil)
        #expect(rig.signaller.sent.isEmpty)
    }

    @Test func cancelSignalsNothing() async {
        let rig = DashboardRig([session(state: .working)])
        await rig.dashboard.stop(["s1"])
        rig.dashboard.cancelStop()
        #expect(rig.dashboard.stopQuestion == nil)
        #expect(rig.signaller.sent.isEmpty)
    }

    @Test func aBulkStopAsksOnceAndSkipsWhatItMayNotStop() async {
        let rig = DashboardRig([
            session(), session("s2", pid: 502, state: .working, tty: "ttys004"),
            session("s3", pid: 503, place: .orca, cwd: "/code/web")
        ])
        await rig.dashboard.stop(["s1", "s2", "s3"])
        #expect(rig.dashboard.stopQuestion?.title == "Stop 2 sessions?")
        #expect(rig.dashboard.stopQuestion?.message == "1 may be in the middle of a turn.")
        #expect(rig.signaller.sent.isEmpty)

        await rig.dashboard.confirmStop()
        #expect(rig.signalledPids == [501, 502])
        #expect(rig.dashboard.notice == "Stopped 2. web: runs in Orca: switch it there.")
    }

    @Test func aSessionThatStartedWorkingIsAskedAgain() async {
        let rig = DashboardRig([session()])
        rig.list.update("s1") { $0.state = .working }
        await rig.dashboard.stop(["s1"])
        #expect(rig.signaller.sent.isEmpty)
        #expect(rig.dashboard.stopQuestion?.title == "Stop app?")
    }

    @Test func aProcessThatIgnoresBothSignalsIsReportedNeverKilled() async {
        let rig = DashboardRig([session()], reaction: .ignore)
        await rig.dashboard.stop(["s1"])
        #expect(rig.signaller.signals == [.interrupt, .terminate])
        #expect(rig.dashboard.notice == "app: didn't stop (never force-killed).")
    }
}

// Contract D4.2: Move to account, one row, several, and everything on one account.
@MainActor
@Suite struct SessionsMoveTests {
    @Test func aMoveResumesTheSessionOnTheTargetInItsOwnTab() async {
        let rig = DashboardRig([session()])
        await rig.dashboard.move(["s1"], to: "acc-b")
        #expect(rig.terminals.calls == [
            .type("cd '/code/app' && env CLAUDE_CONFIG_DIR='/profiles/b' claude --resume 's1'",
                  TerminalTab(app: .terminal, tty: "ttys003"))
        ])
        #expect(rig.dashboard.notice == "Moved 1 to Personal.")
    }

    @Test func aBusySessionIsReportedAndLeftRunning() async {
        let rig = DashboardRig([session(state: .working)])
        await rig.dashboard.move(["s1"], to: "acc-b")
        #expect(rig.signaller.sent.isEmpty)
        #expect(rig.dashboard.notice == "app: still busy after the wait, left on Work.")
    }

    @Test func aBulkMoveMovesOnlyRowsThatOfferIt() async {
        let rig = DashboardRig([
            session(), session("s2", pid: 502, tty: "ttys004", cwd: "/code/web"),
            session("s3", pid: 503, place: .orca, cwd: "/code/orca"),
            session("s4", pid: 504, place: .vscode, tty: nil, cwd: "/code/vs")
        ])
        await rig.dashboard.move(["s1", "s2", "s3", "s4"], to: "acc-b")
        #expect(rig.signalledPids == [501, 502])
        #expect(rig.dashboard.notice
                == "Moved 2 to Personal. orca: runs in Orca: switch it there. "
                + "vs: runs in VS Code: reload VS Code instead.")
    }

    @Test func moveEverythingOnOneAccountToAnother() async {
        let rig = DashboardRig([
            session(), session("s2", pid: 502, tty: "ttys004", onPersonal),
            session("s3", pid: 503, tty: "ttys005", cwd: "/code/api")
        ])
        await rig.dashboard.moveAll(from: "acc-a", to: Account.systemId)
        #expect(rig.signalledPids == [501, 503])
        #expect(rig.terminals.calls.allSatisfy { call in
            if case let .type(command, _) = call { return command.contains("env -u CLAUDE_CONFIG_DIR") }
            return false
        })
        #expect(rig.dashboard.notice == "Moved 2 to System default.")
    }
}

// Contract D3.1, D4.1, D4.4: Focus, Switch in Orca, the resume command and Finder.
@MainActor
@Suite struct SessionsActionTests {
    @Test func focusBringsTheTabForward() async {
        let rig = DashboardRig([session()])
        await rig.dashboard.focus("s1")
        #expect(rig.terminals.calls == [.focus(.tab(TerminalTab(app: .terminal, tty: "ttys003")))])
        #expect(rig.dashboard.notice == nil)
    }

    @Test func aTabThatIsGoneIsReported() async {
        let rig = DashboardRig([session()])
        rig.terminals.result.mutate { $0 = .notFound }
        await rig.dashboard.focus("s1")
        #expect(rig.dashboard.notice == "app's tab is gone.")
    }

    @Test func switchInOrcaOnlyBringsOrcaForward() async {
        let rig = DashboardRig([session(place: .orca)])
        await rig.dashboard.switchInOrca("s1")
        #expect(rig.terminals.calls == [.focus(.orca)])
        #expect(rig.signaller.sent.isEmpty)
        #expect(rig.dashboard.notice == "Switch app's account in Orca.")
    }

    @Test func copyResumeCommandUsesTheSessionsOwnAccount() {
        let rig = DashboardRig([session()])
        rig.dashboard.copyResumeCommand("s1")
        let command = "cd '/code/app' && env CLAUDE_CONFIG_DIR='/profiles/a' claude --resume 's1'"
        #expect(rig.workspace.copied.value == [command])
        #expect(rig.dashboard.notice == "Resume command copied.")
    }

    @Test func aScanOnlyRowHasNothingToCopy() {
        let rig = DashboardRig([session("pid-501")])
        rig.dashboard.copyResumeCommand("pid-501")
        #expect(rig.workspace.copied.value.isEmpty)
    }

    @Test func openFolderAndRevealTranscriptGoToFinder() {
        let rig = DashboardRig([session { $0.transcriptPath = "/code/.claude/s1.jsonl" }])
        rig.dashboard.openFolder("s1")
        rig.dashboard.revealTranscript("s1")
        #expect(rig.workspace.opened.value == ["/code/app"])
        #expect(rig.workspace.revealed.value == ["/code/.claude/s1.jsonl"])
    }

    @Test func aMissingFolderOrTranscriptIsReported() {
        let rig = DashboardRig([session { $0.transcriptPath = "/code/.claude/s1.jsonl" }])
        rig.workspace.pathsExist.mutate { $0 = false }
        rig.dashboard.openFolder("s1")
        #expect(rig.dashboard.notice == "app's folder isn't there any more.")
        rig.dashboard.revealTranscript("s1")
        #expect(rig.dashboard.notice == "app's transcript isn't there any more.")
    }
}
