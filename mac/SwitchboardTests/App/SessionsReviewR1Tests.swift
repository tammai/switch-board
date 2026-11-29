import Foundation
import Testing
@testable import SwitchboardShared

// Review round 1: CR-03, CR-04/CR-05/S2, CR-06/S3/CR-08, CR-09, S1, S4, UI-01, UI-14 (contract D1.1, D2.3, D3.3, D4.0,
// D4.3–D4.5).
@MainActor
@Suite struct SessionsReviewR1Tests {
    // S1: a config dir that matches no account never goes into a command.
    @Test func aRowOnAnUnknownConfigDirOffersNoResumeCommand() {
        let unknown = session { row in
            row.accountId = nil
            row.configDir = .path("/elsewhere")
        }
        let ended = session("s2", pid: 502, state: .endedUnexpectedly) { row in
            row.accountId = nil
            row.configDir = .path("/elsewhere")
        }
        let rig = DashboardRig([unknown, ended])
        #expect(rig.item("s1")?.actions.contains(.copyResumeCommand) == false)
        #expect(rig.item("s2")?.actions.contains(.copyResumeCommand) == false)
        rig.dashboard.copyResumeCommand("s1")
        #expect(rig.workspace.copied.value.isEmpty)
    }

    // S4: control, format and separator characters from a hook file's folder never reach a dialog as they are.
    @Test func theProjectNameReplacesControlFormatAndSeparatorCharacters() {
        let rig = DashboardRig([session(cwd: "/code/a\nb\u{202E}c\u{2028}d\u{0007}e")])
        #expect(rig.item("s1")?.project == "a b c d e")
    }

    // CR-03 / D4.0: an action that can't run says why.
    @Test func anActionOnARowThatIsGoneSaysSo() async {
        let rig = DashboardRig([session()])
        rig.dashboard.update(sessions: [], accounts: dashboardAccounts, labels: [:], settings: AppSettings())
        await rig.dashboard.focus("s1")
        #expect(rig.dashboard.notice == "That session is no longer running.")
        #expect(rig.terminals.calls.isEmpty)
    }

    @Test func anActionARowNoLongerOffersSaysWhy() async {
        let rig = DashboardRig([session(state: .endedUnexpectedly), session("pid-502", pid: 502)])
        await rig.dashboard.focus("s1")
        #expect(rig.dashboard.notice == "app: ended.")
        rig.dashboard.copyResumeCommand("pid-502")
        #expect(rig.dashboard.notice == "app: not available for this session.")
    }

    @Test func aMoveToAnAccountThatCantTakeSessionsSaysSo() async {
        let rig = DashboardRig([session()])
        await rig.dashboard.move(["s1"], to: "acc-c")
        #expect(rig.dashboard.notice == "That account can't take sessions any more.")
        await rig.dashboard.move(["s1"], to: "nope")
        #expect(rig.dashboard.notice == "That account can't take sessions any more.")
        #expect(rig.signaller.sent.isEmpty)
    }

    @Test func rowsThatAreGoneAreNamedInAMoveResult() async {
        let rig = DashboardRig([session()])
        await rig.dashboard.move(["s1", "gone"], to: "acc-b")
        #expect(rig.dashboard.notice == "Moved 1 to Personal. That session is no longer running.")
    }

    @Test func eachActionClearsThePreviousResult() async {
        let rig = DashboardRig([session()])
        rig.dashboard.copyResumeCommand("s1")
        #expect(rig.dashboard.notice != nil)
        await rig.dashboard.focus("s1")
        #expect(rig.dashboard.notice == nil)
    }

    // CR-06 / D3.3: while a move runs, the row offers only the Finder and copy actions and isn't stopped again.
    @Test func aRowBeingMovedIsBusyAndCantBeStopped() async {
        let rig = DashboardRig([session()])
        let seen = LockedBox<Set<SessionRowAction>?>(nil)
        let stopNotice = LockedBox<String?>(nil)
        rig.terminals.onRelaunch.mutate { hook in
            hook = { @Sendable in
                let actions = await rig.item("s1")?.actions
                seen.mutate { $0 = actions }
                await rig.dashboard.stop(["s1"])
                let notice = await rig.dashboard.notice
                stopNotice.mutate { $0 = notice }
            }
        }
        await rig.dashboard.move(["s1"], to: "acc-b")
        #expect(seen.value == [.copyResumeCommand, .openFolder])
        #expect(stopNotice.value == "app: a move or stop is already running.")
        #expect(rig.signaller.sent.count == 1)
        #expect(rig.item("s1")?.isBusy == false)
    }

    // S3 / CR-08: a stop confirmed while a move runs on the same row signals nothing more.
    @Test func aConfirmedStopSkipsARowThatIsBeingMoved() async {
        let rig = DashboardRig([session(state: .working)])
        await rig.dashboard.stop(["s1"])
        #expect(rig.dashboard.stopQuestion != nil)
        rig.list.update("s1") { $0.state = .idle }
        rig.terminals.onRelaunch.mutate { hook in
            hook = { @Sendable in await rig.dashboard.confirmStop() }
        }
        await rig.dashboard.move(["s1"], to: "acc-b")
        #expect(rig.signaller.sent.count == 1)
    }

    // CR-06: *Max wait* comes from Settings.
    @Test func aMoveWaitsAsLongAsSettingsSay() async {
        var settings = AppSettings()
        settings.restartMaxWaitSec = 10
        let rig = DashboardRig([session(state: .working)], settings: settings)
        let start = rig.clock.now()
        await rig.dashboard.move(["s1"], to: "acc-b")
        let waited = rig.clock.now().timeIntervalSince(start)
        #expect(waited >= 10)
        #expect(waited < 60)
    }

    // CR-09: cancelling a second stop question still shows what happened.
    @Test func cancellingARepeatedQuestionKeepsTheResult() async {
        let rig = DashboardRig([session(), session("s3", pid: 503, place: .orca, cwd: "/code/web")])
        rig.list.update("s1") { $0.state = .working }
        await rig.dashboard.stop(["s1", "s3"])
        #expect(rig.dashboard.stopQuestion?.title == "Stop app?")
        rig.dashboard.cancelStop()
        #expect(rig.dashboard.notice == "web: runs in Orca: switch it there.")
        #expect(rig.signaller.sent.isEmpty)
    }

    // UI-01 / D2.3: the chip says whether its filter is on.
    @Test func theChipSaysWhetherItsFilterIsOn() {
        let rig = DashboardRig([session(state: .needsYou)])
        #expect(rig.dashboard.needsYouChipText == "Needs you · 1")
        rig.dashboard.needsYouOnly = true
        #expect(rig.dashboard.needsYouChipText == "Only needs you · 1")
    }

    // UI-14 / D4.5: a context menu on several rows offers their common targets.
    @Test func severalRowsOfferTheirCommonTargets() {
        let rig = DashboardRig([session(), session("s2", pid: 502, onPersonal), session("s3", pid: 503, place: .orca)])
        #expect(rig.dashboard.moveTargets(for: ["s1", "s2", "s3"]).map(\.id) == [Account.systemId])
        #expect(rig.dashboard.moveTargets(for: ["s3"]).isEmpty)
    }
}

// CR-04 / CR-05 / S2: what Finder is asked to do with a path from a hook file (contract D4.4).
@Suite struct FinderTargetTests {
    private func resolved(_ url: URL) -> URL {
        URL(fileURLWithPath: url.path.withCString { pointer in
            guard let real = realpath(pointer, nil) else { return url.path }
            defer { free(real) }
            return String(cString: real)
        })
    }

    @Test func anExistingFolderIsOpenedAndAFileIsSelected() throws {
        let home = try TempHome()
        let folder = home.url.appendingPathComponent("code/app", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("s1.jsonl")
        try Data("{}".utf8).write(to: file)

        #expect(FinderSessionsWorkspace.folderTarget(folder.path) == .open(resolved(folder)))
        #expect(FinderSessionsWorkspace.fileTarget(file.path) == .select(resolved(file)))
        #expect(FinderSessionsWorkspace.folderTarget(file.path) == nil)
        #expect(FinderSessionsWorkspace.fileTarget(folder.path) == nil)
    }

    @Test func missingAndRelativePathsAreRefused() throws {
        let home = try TempHome()
        #expect(FinderSessionsWorkspace.folderTarget(home.url.appendingPathComponent("nope").path) == nil)
        #expect(FinderSessionsWorkspace.folderTarget("code/app") == nil)
        #expect(FinderSessionsWorkspace.fileTarget("s1.jsonl") == nil)
    }

    @Test func anAppBundleIsOnlySelectedEvenThroughASymlink() throws {
        let home = try TempHome()
        let bundle = home.url.appendingPathComponent("Evil.app", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle.appendingPathComponent("Contents/MacOS"),
                                                withIntermediateDirectories: true)
        let link = home.url.appendingPathComponent("innocent")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: bundle)

        #expect(FinderSessionsWorkspace.folderTarget(bundle.path) == .select(resolved(bundle)))
        #expect(FinderSessionsWorkspace.folderTarget(link.path) == .select(resolved(bundle)))
    }

    @Test func aTranscriptThatIsAFolderOrAppIsRefused() throws {
        let home = try TempHome()
        let bundle = home.url.appendingPathComponent("s1.jsonl.app", isDirectory: true)
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        #expect(FinderSessionsWorkspace.fileTarget(bundle.path) == nil)
    }
}
