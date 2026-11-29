import Foundation
import Testing
@testable import SwitchboardShared

// Review round 2: R2-01, R2-02, R2-06, R2-07 (contract D4.0, D4.3, D5).
@MainActor
@Suite struct SessionsReviewR2Tests {
    // R2-01: a bulk action with nothing left to act on says so.
    @Test func aBulkActionWithNothingLeftSaysSo() async {
        let rig = DashboardRig([session(place: .orca)])
        await rig.dashboard.moveAll(from: "acc-a", to: "acc-b")
        #expect(rig.dashboard.notice == "No session to move.")
        await rig.dashboard.stopSelected()
        #expect(rig.dashboard.notice == "No session to stop.")
        #expect(rig.signaller.sent.isEmpty)
    }

    // R2-02: confirming a repeated question counts the sessions the first stop already stopped.
    @Test func confirmingARepeatedQuestionKeepsTheEarlierCount() async {
        let rig = DashboardRig([session(), session("s2", pid: 502, tty: "ttys004", cwd: "/code/web")])
        rig.list.update("s2") { $0.state = .working }
        await rig.dashboard.stop(["s1", "s2"])
        #expect(rig.dashboard.stopQuestion?.title == "Stop web?")
        #expect(rig.dashboard.notice == "Stopped 1.")
        await rig.dashboard.confirmStop()
        #expect(rig.dashboard.notice == "Stopped 2.")
    }

    // R2-07: cancelling shows that stop's own result, not whatever another window showed meanwhile.
    @Test func cancellingShowsThatStopsOwnResult() async {
        let rig = DashboardRig([session(), session("s2", pid: 502, tty: "ttys004", cwd: "/code/web")])
        rig.list.update("s2") { $0.state = .working }
        await rig.dashboard.stop(["s1", "s2"])
        rig.dashboard.notice = "Resume command copied."
        rig.dashboard.cancelStop()
        #expect(rig.dashboard.notice == "Stopped 1.")
    }

    // R2-06: a failed relaunch doesn't point at an action the row may not offer.
    @Test func aFailedRelaunchSaysToResumeByHand() {
        #expect(SessionText.why(.relaunchFailed, account: "Work", target: "Personal")
                == "stopped but didn't resume: resume it by hand")
    }
}
