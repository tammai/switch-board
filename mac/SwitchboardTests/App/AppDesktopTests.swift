import Foundation
import Testing
@testable import SwitchboardShared

/// Work signed in on Desktop and saved, Personal saved, after launch.
@MainActor
private func desktopAccounts(_ harness: AppHarness) async throws {
    await harness.model.launch(startLoops: false)
    try await harness.addAccount("acc-a", label: "Work")
    try await harness.addAccount("acc-b", label: "Personal")
    try DesktopHarness.write(["Cookies": "cookie-work", "config.json": "{}"],
                             in: harness.home.root.claudeDesktopDataDir)
    let personal = harness.home.root.desktopSnapshotsDir.appendingPathComponent("acc-b")
    try DesktopHarness.write(["Cookies": "cookie-personal", "config.json": "{}"], in: personal)
    try await harness.vault.save(DesktopLogin(accountId: "acc-b", snapshotPath: personal.path, status: .ready,
                                              lastVerifiedAt: nil))
    await harness.model.saveDesktopLogin(as: "acc-a")
}

@MainActor
private func row(_ harness: AppHarness, _ id: String) throws -> AccountRow {
    try #require(harness.model.accounts.first { $0.id == id })
}

// Contract D6.
@MainActor
@Suite struct AppDesktopTests {
    @Test func rowsOfferSwitchDesktopForSavedLoginsAndMarkTheDesktopActiveAccount() async throws {
        let harness = try AppHarness()
        try await desktopAccounts(harness)

        #expect(try row(harness, "acc-a").isDesktopActive)
        #expect(try !row(harness, "acc-a").canSwitchDesktop)
        #expect(try !row(harness, "acc-b").isDesktopActive)
        #expect(try row(harness, "acc-b").canSwitchDesktop)
        #expect(try !row(harness, Account.systemId).canSwitchDesktop)
    }

    @Test func switchingDesktopPostsTheSummaryAndListsItInActivity() async throws {
        let harness = try AppHarness()
        try await desktopAccounts(harness)

        await harness.model.switchDesktop(to: "acc-b")

        let last = try #require(harness.notifier.posted.last)
        #expect(last.id == "desktop-switch")
        #expect(last.title == "Claude Desktop switched to Personal")
        #expect(try row(harness, "acc-b").isDesktopActive)
        #expect(try row(harness, "acc-a").canSwitchDesktop)
        #expect(harness.model.activity.first?.text.hasPrefix("Desktop: Work → Personal") == true)
        #expect(try await harness.vault.activeState(.code) == nil)
    }

    @Test func switchingWhileClaudeRunsAsksFirstAndRunsOnlyWhenConfirmed() async throws {
        let harness = try AppHarness()
        try await desktopAccounts(harness)
        harness.desktopApp.running.mutate { $0 = true }

        await harness.model.switchDesktop(to: "acc-b")
        let question = try #require(harness.model.desktopConfirmation)
        #expect(question.title == "Quit Claude?")
        #expect(question.message.contains("Personal"))
        #expect(harness.desktopApp.recordedCalls.isEmpty)

        harness.model.cancelDesktopAction()
        #expect(harness.model.desktopConfirmation == nil)
        #expect(harness.desktopApp.recordedCalls.isEmpty)

        await harness.model.switchDesktop(to: "acc-b")
        await harness.model.confirmDesktopAction()
        #expect(harness.model.desktopConfirmation == nil)
        #expect(harness.desktopApp.recordedCalls == [.quit, .open])
        #expect(try row(harness, "acc-b").isDesktopActive)
    }

    @Test func aFailedDesktopSwitchIsPostedWithTheError() async throws {
        let harness = try AppHarness()
        try await desktopAccounts(harness)
        try Data("[]".utf8).write(to: harness.home.root.claudeDesktopDataDir.appendingPathComponent("config.json"))

        await harness.model.switchDesktop(to: "acc-b")

        let last = try #require(harness.notifier.posted.last)
        #expect(last.id == "desktop-switch")
        #expect(last.title == "Couldn't switch Claude Desktop to Personal")
        #expect(!last.body.isEmpty)
        #expect(try row(harness, "acc-a").isDesktopActive)
    }

    @Test func launchFinishesAnInterruptedSwapAndSaysSo() async throws {
        let home = try TempHome()
        let first = try AppHarness(home: home)
        try await desktopAccounts(first)
        let services = try first.services
        let captured = LockedBox<TempHome?>(nil)
        await services.desktop.setOnStep { step in
            guard step == .outgoingSaved, captured.value == nil else { return }
            let copy = try TempHome()
            try FileManager.default.removeItem(at: copy.url)
            try FileManager.default.copyItem(at: home.url, to: copy.url)
            captured.mutate { $0 = copy }
        }
        await first.model.switchDesktop(to: "acc-b")

        let second = try AppHarness(home: try #require(captured.value))
        await second.model.launch(startLoops: false)

        #expect(second.model.message?.contains("Claude Desktop") == true)
        #expect(try row(second, "acc-a").isDesktopActive)
        let live = DesktopHarness.files(in: second.home.root.claudeDesktopDataDir)
        #expect(live["Cookies"] == "cookie-work")
    }

    @Test func signInAnotherAsksAndThenTellsTheUserToSaveTheNewLogin() async throws {
        let harness = try AppHarness()
        try await desktopAccounts(harness)
        harness.desktopApp.running.mutate { $0 = true }

        await harness.model.signInAnotherDesktopAccount()
        #expect(harness.model.desktopConfirmation != nil)
        await harness.model.confirmDesktopAction()

        #expect(harness.model.message?.contains("Save current Desktop login as") == true)
        #expect(try !row(harness, "acc-a").isDesktopActive)
    }
}
