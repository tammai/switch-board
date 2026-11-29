import Foundation
import Testing
@testable import SwitchboardShared

// Contract D1: what a row shows.
@MainActor
@Suite struct SessionsRowTests {
    @Test func aRowShowsAccountProjectWhereStateAndTimes() throws {
        let rig = DashboardRig([session { row in
            row.startedAt = Date(timeIntervalSince1970: 1_764_400_000)
            row.lastActivityAt = Date(timeIntervalSince1970: 1_764_400_060)
        }])
        let item = try #require(rig.item("s1"))

        #expect(item.accountLabel == "Work")
        #expect(item.tint == .orange)
        #expect(item.project == "app")
        #expect(item.placeText == "Terminal · ttys003")
        #expect(item.stateText == "Idle")
        #expect(item.stateSymbol == "moon.zzz")
        #expect(item.started == "07:06")
        #expect(item.lastActivity == "07:07")
        #expect(item.accessibilityLabel == "app, Idle, Work, Terminal · ttys003")
    }

    @Test(arguments: [
        (SessionState.working, "Working", "circle.fill"),
        (.needsYou, "Needs you", "exclamationmark.bubble.fill"),
        (.endedUnexpectedly, "Ended unexpectedly", "exclamationmark.triangle"),
        (.idle, "Idle", "moon.zzz")
    ])
    func eachStateHasTextAndSymbol(state: SessionState, text: String, symbol: String) throws {
        let item = try #require(DashboardRig([session(state: state)]).item("s1"))
        #expect(item.stateText == text)
        #expect(item.stateSymbol == symbol)
    }

    @Test func titleModelContextAndCostAreEmptyWithAHint() throws {
        let item = try #require(DashboardRig([session()]).item("s1"))
        #expect(item.title == nil)
        #expect(item.detailHint == "Not available yet.")
        #expect(!item.isLimited)
    }

    @Test func aScanOnlyRowIsLimitedAndSaysToRestartIt() throws {
        let item = try #require(DashboardRig([session("pid-501", place: .unknown, tty: nil, cwd: nil)]).item("pid-501"))
        #expect(item.isLimited)
        #expect(item.detailHint == "Started before session hooks were on: restart it for full details.")
        #expect(item.stateText == "No hooks")
        #expect(item.stateSymbol == "questionmark.circle")
        #expect(item.accountLabel == "Unknown account")
        #expect(item.tint == nil)
        #expect(item.project == "Unknown folder")
        #expect(item.placeText == "Unknown")
    }

    @Test func aHiddenAccountKeepsItsLabel() throws {
        let rig = DashboardRig([session { $0.accountId = "acc-h" }], labels: ["acc-h": "Old"])
        #expect(try #require(rig.item("s1")).accountLabel == "Old")
    }

    @Test func theTitleColumnFollowsTheSetting() {
        var settings = AppSettings()
        #expect(DashboardRig([session()], settings: settings).dashboard.showsTitles)
        settings.showSessionTitles = false
        #expect(!DashboardRig([session()], settings: settings).dashboard.showsTitles)
    }
}

// Contract D2: grouping, filter, search and the count.
@MainActor
@Suite struct SessionsGroupingTests {
    @Test func byAccountIsTheDefaultWithSystemDefaultFirstAndUnknownLast() {
        let rig = DashboardRig([
            session("s1"), session("s2", pid: 502, onPersonal), session("s3", pid: 503, onSystem),
            session("pid-504", pid: 504)
        ])
        #expect(rig.dashboard.grouping == .account)
        #expect(rig.dashboard.groups.map(\.title) == ["System default", "Work", "Personal", "Unknown account"])
        #expect(rig.dashboard.groups.map { $0.items.map(\.id) } == [["s3"], ["s1"], ["s2"], ["pid-504"]])
    }

    @Test func byProjectIsKeyedByPathAndSortedByFolderName() {
        let rig = DashboardRig([
            session("s1", cwd: "/code/zeta"), session("s2", pid: 502, cwd: "/other/alpha"),
            session("s3", pid: 503, cwd: "/code/alpha"), session("s4", pid: 504, cwd: nil)
        ])
        rig.dashboard.grouping = .project
        #expect(rig.dashboard.groups.map(\.title) == ["alpha", "alpha", "zeta", "Unknown folder"])
        #expect(rig.dashboard.groups.map { $0.items.map(\.id) } == [["s3"], ["s2"], ["s1"], ["s4"]])
    }

    @Test func byStateFollowsTheFixedOrderAndLeavesEmptyGroupsOut() {
        let rig = DashboardRig([
            session("s1", state: .endedUnexpectedly), session("s2", pid: 502, state: .idle),
            session("pid-503", pid: 503), session("s4", pid: 504, state: .working),
            session("s5", pid: 505, state: .needsYou)
        ])
        rig.dashboard.grouping = .state
        #expect(rig.dashboard.groups.map(\.title) == ["Needs you", "Working", "Idle", "No hooks", "Ended unexpectedly"])

        let idleOnly = DashboardRig([session()])
        idleOnly.dashboard.grouping = .state
        #expect(idleOnly.dashboard.groups.map(\.title) == ["Idle"])
    }

    @Test func rowsInAGroupSortByProjectThenId() {
        let rig = DashboardRig([
            session("s3", pid: 503, cwd: "/code/web"), session("s2", pid: 502, cwd: "/code/api"),
            session("s1", cwd: "/code/web")
        ])
        #expect(rig.dashboard.items.map(\.id) == ["s2", "s1", "s3"])
    }

    @Test func theNeedsYouFilterAndSearchCombineButTheCountDoesNot() {
        let rig = DashboardRig([
            session("s1", state: .needsYou), session("s2", pid: 502, state: .working),
            session("s3", pid: 503, state: .needsYou, cwd: "/code/web")
        ])
        #expect(rig.dashboard.needsYouCount == 2)
        rig.dashboard.needsYouOnly = true
        #expect(rig.dashboard.items.map(\.id) == ["s1", "s3"])
        rig.dashboard.searchText = "WEB"
        #expect(rig.dashboard.items.map(\.id) == ["s3"])
        #expect(rig.dashboard.needsYouCount == 2)
    }

    @Test func searchIgnoresCaseAndDiacriticsAndBlankMatchesAll() {
        let rig = DashboardRig([session("s1", cwd: "/code/café"), session("s2", pid: 502, cwd: "/code/api")])
        rig.dashboard.searchText = "CAFE"
        #expect(rig.dashboard.items.map(\.id) == ["s1"])
        rig.dashboard.searchText = "   "
        #expect(rig.dashboard.items.count == 2)
    }

    @Test func theCountIsTheMenuBarBadgeRule() {
        let rows = [session("s1", state: .needsYou), session("s2", pid: 502, state: .needsYou),
                    session("s3", pid: 503, state: .working)]
        #expect(SessionsDashboard.needsYouCount(rows) == 2)
    }
}

// Contract D3: which actions a row offers.
@MainActor
@Suite struct SessionsActionsOfferedTests {
    private func actions(_ row: RunningSession, accounts: [DashboardAccount] = dashboardAccounts)
        -> Set<SessionRowAction> {
        DashboardRig([row], accounts: accounts).item(row.id)?.actions ?? []
    }

    @Test func anOrcaSessionOffersFocusAndSwitchInOrcaOnly() {
        #expect(actions(session(place: .orca) { withTranscript(&$0) }) == [.focus, .switchInOrca])
    }

    @Test func anEndedSessionOffersOnlyResumeFolderAndTranscript() {
        #expect(actions(session(state: .endedUnexpectedly) { withTranscript(&$0) })
                == [.copyResumeCommand, .openFolder, .revealTranscript])
    }

    @Test func anIdleTerminalSessionOffersEverything() {
        #expect(actions(session { withTranscript(&$0) })
                == [.focus, .move, .stop, .copyResumeCommand, .openFolder, .revealTranscript])
    }

    @Test(arguments: [
        session(agentTeam: true), session(place: .other, remote: true), session(place: .unknown),
        session(place: .iterm, remote: true)
    ])
    func sessionsSwitchboardLeavesAloneOfferNoMoveOrStop(row: RunningSession) {
        let offered = actions(row)
        #expect(!offered.contains(.move))
        #expect(!offered.contains(.stop))
    }

    @Test func aVSCodeSessionCanBeFocusedAndStoppedButNotMoved() {
        #expect(actions(session(place: .vscode, tty: nil)) == [.focus, .stop, .copyResumeCommand, .openFolder])
    }

    @Test func aScanOnlySessionHasNoMoveAndNoResumeCommand() {
        #expect(actions(session("pid-501")) == [.focus, .stop, .openFolder])
    }

    @Test func anITermSessionWithoutATtyCantBeFocused() {
        #expect(!actions(session(place: .iterm, tty: nil)).contains(.focus))
    }

    @Test func moveTargetsLeaveOutTheOwnAccountAndUnusableOnes() throws {
        let rig = DashboardRig([session(), session("s2", pid: 502, onSystem)])
        #expect(try #require(rig.item("s1")).moveTargets.map(\.id) == [Account.systemId, "acc-b"])
        #expect(try #require(rig.item("s2")).moveTargets.map(\.id) == ["acc-a", "acc-b"])
    }

    @Test func noOtherUsableAccountMeansNoMove() {
        #expect(!actions(session(), accounts: [dashboardAccounts[1], dashboardAccounts[3]]).contains(.move))
    }
}

// Contract D4.5: selection and the panel's keys.
@MainActor
@Suite struct SessionsSelectionTests {
    @Test func selectionKeepsOnlyListedRows() {
        let rig = DashboardRig([session(), session("s2", pid: 502)])
        rig.dashboard.selection = ["s1", "s2"]
        rig.dashboard.update(sessions: [session()], accounts: dashboardAccounts, labels: [:], settings: AppSettings())
        #expect(rig.dashboard.selection == ["s1"])
    }

    @Test func returnFocusesTheSingleSelectedRow() async {
        let rig = DashboardRig([session(), session("s2", pid: 502, tty: "ttys004")])
        rig.dashboard.selection = ["s2"]
        await rig.dashboard.openSelected()
        #expect(rig.terminals.calls == [.focus(.tab(TerminalTab(app: .terminal, tty: "ttys004")))])

        rig.dashboard.selection = ["s1", "s2"]
        await rig.dashboard.openSelected()
        #expect(rig.terminals.calls.count == 1)
    }

    @Test func commandMOffersTheTargetsCommonToTheSelection() {
        let rig = DashboardRig([session(), session("s2", pid: 502, onPersonal)])
        rig.dashboard.selection = ["s1", "s2"]
        #expect(rig.dashboard.selectionMoveTargets.map(\.id) == [Account.systemId])
        rig.dashboard.selection = ["s1"]
        #expect(rig.dashboard.selectionMoveTargets.map(\.id) == [Account.systemId, "acc-b"])
    }

    @Test func deleteAsksToStopTheSelection() async {
        let rig = DashboardRig([session(state: .working), session("s2", pid: 502)])
        rig.dashboard.selection = ["s1", "s2"]
        await rig.dashboard.stopSelected()
        #expect(rig.dashboard.stopQuestion?.title == "Stop 2 sessions?")
        #expect(rig.signaller.sent.isEmpty)
    }
}

private func withTranscript(_ row: inout RunningSession) { row.transcriptPath = "/code/.claude/s1.jsonl" }
