import Foundation
import Testing
@testable import SwitchboardShared

// Contract A3.2: a Code switch clears only its own earlier failure from the popover.
@MainActor
@Suite struct AppMessageTests {
    private func twoAccounts() async throws -> AppHarness {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)
        try await harness.addAccount("acc-a", label: "Work")
        try await harness.addAccount("acc-b", label: "Personal")
        await harness.model.reload()
        return harness
    }

    @Test func aCodeSwitchKeepsTheDesktopRecoveryMessage() async throws {
        let harness = try await twoAccounts()
        harness.model.showDesktopRecovery(.unreadable)
        let shown = try #require(harness.model.message)

        await harness.model.switchCode(to: "acc-a")
        await harness.model.outcomesHandled(atLeast: 1)

        #expect(harness.model.message == shown)
    }

    @Test func aCodeSwitchStillClearsAnEarlierCodeSwitchFailure() async throws {
        let harness = try await twoAccounts()
        try FileManager.default.removeItem(at: harness.home.root.profilesDir.appendingPathComponent("acc-b"))
        await harness.model.switchCode(to: "acc-b")
        #expect(harness.model.message?.hasPrefix("Couldn't switch to Personal") == true)

        await harness.model.switchCode(to: "acc-a")
        await harness.model.outcomesHandled(atLeast: 1)

        #expect(harness.model.message == nil)
    }
}
