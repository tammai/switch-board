import Foundation
import Testing
@testable import SwitchboardShared

// Contract D6.2: an unsaved Desktop login turns a switch into a *Switch Anyway?* question.
@MainActor
@Suite struct AppDesktopSwitchAnywayTests {
    /// Work saved and Desktop-active, Personal saved, then *Sign in another account* left files no account owns.
    private func unsavedLogin() async throws -> AppHarness {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)
        try await harness.addAccount("acc-a", label: "Work")
        try await harness.addAccount("acc-b", label: "Personal")
        let live = harness.home.root.claudeDesktopDataDir
        try DesktopHarness.write(["Cookies": "cookie-work", "config.json": "{}"], in: live)
        await harness.model.saveDesktopLogin(as: "acc-a")
        await harness.model.signInAnotherDesktopAccount()
        try DesktopHarness.write(["config.json": #"{"signedOut":true}"#], in: live)
        return harness
    }

    @Test func aSwitchRefusedForAnUnsavedLoginAsksToSwitchAnyway() async throws {
        let harness = try await unsavedLogin()

        await harness.model.switchDesktop(to: "acc-a")

        let question = try #require(harness.model.desktopConfirmation)
        #expect(question.title == "Switch Anyway?")
        #expect(question.confirmTitle == "Switch Anyway")
        #expect(question.message.contains("no saved account owns"))
        #expect(question.message.contains("backup"))
        let live = DesktopHarness.files(in: harness.home.root.claudeDesktopDataDir)
        #expect(live["config.json"] == #"{"signedOut":true}"#)
    }

    @Test func theQuestionWarnsOfAStoppedReplyAndTheBackupLimitAndReturnDoesNotConfirmIt() async throws {
        let harness = try await unsavedLogin()

        await harness.model.switchDesktop(to: "acc-a")

        let question = try #require(harness.model.desktopConfirmation)
        #expect(question.message.contains("A reply in progress stops."))
        #expect(question.message.contains("newest 10"))
        #expect(!question.confirmIsDefault)
    }

    @Test func withClaudeRunningOneQuestionCoversTheQuitAndNamesTheBackupFolder() async throws {
        let harness = try await unsavedLogin()
        harness.desktopApp.running.mutate { $0 = true }

        await harness.model.switchDesktop(to: "acc-a")
        let question = try #require(harness.model.desktopConfirmation)
        #expect(question.message.contains("desktop-backups"))
        await harness.model.confirmDesktopAction(question)

        #expect(harness.model.desktopConfirmation == nil)
        #expect(harness.desktopApp.recordedCalls.suffix(2) == [.quit, .open])
        let live = DesktopHarness.files(in: harness.home.root.claudeDesktopDataDir)
        #expect(live["Cookies"] == "cookie-work")
    }

    @Test func confirmingSwitchesAndCancellingChangesNothing() async throws {
        let harness = try await unsavedLogin()
        await harness.model.switchDesktop(to: "acc-a")
        harness.model.cancelDesktopAction()
        let live = harness.home.root.claudeDesktopDataDir
        #expect(DesktopHarness.files(in: live)["config.json"] == #"{"signedOut":true}"#)

        await harness.model.switchDesktop(to: "acc-a")
        let question = try #require(harness.model.desktopConfirmation)
        await harness.model.confirmDesktopAction(question)

        #expect(DesktopHarness.files(in: live)["Cookies"] == "cookie-work")
        #expect(try #require(harness.model.accounts.first { $0.id == "acc-a" }).isDesktopActive)
    }
}
