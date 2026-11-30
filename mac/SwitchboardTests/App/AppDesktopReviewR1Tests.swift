import Foundation
import Testing
@testable import SwitchboardShared

/// Work signed in on Desktop and saved, Personal saved, after launch; the login files hold token-like strings.
@MainActor
private func savedLogins(_ harness: AppHarness) async throws {
    await harness.model.launch(startLoops: false)
    try await harness.addAccount("acc-a", label: "Work")
    try await harness.addAccount("acc-b", label: "Personal")
    try DesktopHarness.write(DesktopHarness.loginA, in: harness.home.root.claudeDesktopDataDir)
    let personal = harness.home.root.desktopSnapshotsDir.appendingPathComponent("acc-b")
    try DesktopHarness.write(DesktopHarness.loginB, in: personal)
    try await harness.vault.save(DesktopLogin(accountId: "acc-b", snapshotPath: personal.path, status: .ready,
                                              lastVerifiedAt: nil))
    await harness.model.saveDesktopLogin(as: "acc-a")
}

/// Review round 1: UI-001, UI-003, UI-004, UI-005, CR-005, CR-010, UI-012.
@MainActor
@Suite struct AppDesktopReviewR1Tests {
    // UI-001 / CR-011: SwiftUI closes the dialog (cancelling) before the button's task runs.
    @Test func confirmingRunsTheActionEvenWhenTheDialogWasDismissedFirst() async throws {
        let harness = try AppHarness()
        try await savedLogins(harness)
        harness.desktopApp.running.mutate { $0 = true }
        await harness.model.switchDesktop(to: "acc-b")
        let question = try #require(harness.model.desktopConfirmation)

        harness.model.cancelDesktopAction()
        await harness.model.confirmDesktopAction(question)

        #expect(harness.desktopApp.recordedCalls == [.quit, .open])
        #expect(harness.model.accounts.first { $0.id == "acc-b" }?.isDesktopActive == true)
    }

    // UI-003
    @Test func aDesktopOperationUnderWayDisablesTheOthersWithoutAFailureNotification() async throws {
        let harness = try AppHarness()
        try await savedLogins(harness)
        harness.desktopApp.running.mutate { $0 = true }
        let gate = Gate()
        harness.desktopApp.quitGate.mutate { $0 = gate }
        let model = harness.model
        await model.switchDesktop(to: "acc-b")
        let question = try #require(model.desktopConfirmation)
        let first = Task { await model.confirmDesktopAction(question) }
        for _ in 0..<1000 where await gate.waiting == 0 { try await Task.sleep(for: .milliseconds(5)) }

        #expect(model.isDesktopBusy)
        let posted = harness.notifier.posted.count
        await model.switchDesktop(to: "acc-a")
        #expect(harness.notifier.posted.count == posted)
        await gate.open()
        await first.value
        #expect(!model.isDesktopBusy)
    }

    // UI-004
    @Test func aSuccessfulDesktopSwitchClearsAnEarlierDesktopError() async throws {
        let harness = try AppHarness()
        try await savedLogins(harness)
        let config = harness.home.root.claudeDesktopDataDir.appendingPathComponent("config.json")
        let good = try Data(contentsOf: config)
        try Data("[]".utf8).write(to: config)
        await harness.model.switchDesktop(to: "acc-b")
        #expect(harness.model.message != nil)

        try good.write(to: config)
        await harness.model.switchDesktop(to: "acc-b")
        #expect(harness.model.message == nil)
    }

    // UI-005
    @Test func theSpokenRowNamesEachSurfaceItIsActiveOn() async throws {
        let harness = try AppHarness()
        try await savedLogins(harness)
        await harness.model.switchCode(to: "acc-a")
        await harness.model.outcomesHandled(atLeast: 1)
        let label = try #require(harness.model.accounts.first { $0.id == "acc-a" }?.accessibilityLabel)
        #expect(label.hasSuffix("active in Code, active on Desktop"))
        #expect(!label.contains("active, active"))
    }

    // CR-005
    @Test func noLoginBytesReachANotificationOrTheMessage() async throws {
        let harness = try AppHarness()
        try await savedLogins(harness)
        await harness.model.switchDesktop(to: "acc-b")
        try Data("[]".utf8).write(to: harness.home.root.claudeDesktopDataDir.appendingPathComponent("config.json"))
        await harness.model.switchDesktop(to: "acc-a")

        #expect(harness.notifier.posted.count >= 2)
        let texts = harness.notifier.posted.flatMap { [$0.title, $0.body] + $0.payload.values }
            + [harness.model.message ?? ""]
        for text in texts {
            for piece in DesktopSecretTests.secretPieces { #expect(!text.contains(piece)) }
        }
    }

    // CR-010, UI-012
    @Test func activityShowsAPutBackDesktopSwitchAsNotDone() async throws {
        let harness = try AppHarness()
        try await savedLogins(harness)
        let cookies = harness.home.root.claudeDesktopDataDir.appendingPathComponent("Cookies")
        await try harness.services.desktop.setOnStep { step in
            if step == .itemCopied("Cookies") { try Data("corrupted".utf8).write(to: cookies) }
        }
        await harness.model.switchDesktop(to: "acc-b")

        let row = try #require(harness.model.activity.first)
        #expect(!row.succeeded)
        #expect(row.text.hasPrefix("Desktop: Work → Personal"))
        #expect(row.text.contains("put back"))
        #expect(!row.text.contains("natively"))
    }
}
