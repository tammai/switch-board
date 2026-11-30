import Foundation
import Testing
@testable import SwitchboardShared

/// Review round 2: UI R2-001, R2-002; code R2-5.
@MainActor
@Suite struct AppDesktopReviewR2Tests {
    func prepared() async throws -> AppHarness {
        let harness = try AppHarness()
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
        return harness
    }

    // R2-001
    @Test func aSuccessfulDesktopSwitchLeavesOtherMessagesAlone() async throws {
        let harness = try await prepared()
        harness.model.message = "Settings couldn't be saved."
        await harness.model.switchDesktop(to: "acc-b")
        #expect(harness.model.message == "Settings couldn't be saved.")
    }

    // R2-002
    @Test func aRowActiveOnlyInCodeNamesItsSurface() async throws {
        let harness = try await prepared()
        await harness.model.switchCode(to: "acc-b")
        await harness.model.outcomesHandled(atLeast: 1)
        let label = try #require(harness.model.accounts.first { $0.id == "acc-b" }?.accessibilityLabel)
        #expect(label.hasSuffix(", active in Code"))
    }

    // R2-5
    @Test func aSwitchThatWorkedButKeptItsJournalIsNotPostedAsAFailure() async throws {
        let harness = try await prepared()
        let folder = harness.home.root.appSupportDir
        try await harness.services.desktop.setOnStep { step in
            if step == .outgoingSaved {
                try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
            }
        }
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }

        await harness.model.switchDesktop(to: "acc-b")

        let last = try #require(harness.notifier.posted.last)
        #expect(last.title == "Claude Desktop switched to Personal")
        #expect(last.body.contains("next launch"))
    }
}
