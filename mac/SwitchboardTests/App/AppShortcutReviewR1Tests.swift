import Foundation
import Testing
@testable import SwitchboardShared

// Contract A7.3: a shortcut that can't switch always says why.
@MainActor
@Suite struct AppShortcutReviewR1Tests {
    private func threeAccounts() async throws -> AppHarness {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)
        try await harness.addAccount("acc-a", label: "Work")
        harness.clock.advance(by: 1)
        try await harness.addAccount("acc-b", label: "Personal")
        await harness.model.reload()
        return harness
    }

    @Test func aShortcutWhileASwitchRunsSaysSoAndStartsNothing() async throws {
        let harness = try await threeAccounts()
        harness.model.switchingAccountId = "acc-a"

        await harness.model.switchCode(toListPosition: 3)

        #expect(try await harness.vault.recentSwitchEvents().isEmpty)
        let last = try #require(harness.notifier.posted.last)
        #expect(last.id == "shortcut")
        #expect(last.title == "Already switching")
        #expect(last.body == "Wait for the switch to Work to finish.")
    }

    @Test func aShortcutAfterTheStoreCouldNotBeReadSaysSoNotZeroAccounts() async throws {
        let harness = try await threeAccounts()
        harness.model.accounts = []

        await harness.model.switchCode(toListPosition: 1)

        let last = try #require(harness.notifier.posted.last)
        #expect(last.id == "shortcut")
        #expect(last.title == "Couldn't switch to account 1")
        #expect(last.body == "Switchboard couldn't read its accounts.")
    }

    @Test func aShortcutAfterAFailedLaunchSaysWhy() async throws {
        let harness = try AppHarness()
        harness.model.launchState = .failed("Switchboard couldn't open its data.")

        await harness.model.switchCode(toListPosition: 2)

        let last = try #require(harness.notifier.posted.last)
        #expect(last.id == "shortcut")
        #expect(last.title == "Couldn't switch to account 2")
        #expect(last.body == "Switchboard couldn't open its data.")
    }

    @Test func noAccountKeepsTheLastSwitchSummary() async throws {
        let harness = try await threeAccounts()
        await harness.model.switchCode(toListPosition: 2)
        try #require(try await harness.vault.activeState(.code)?.accountId == "acc-a")
        await harness.model.outcomesHandled(atLeast: 1)

        await harness.model.switchCode(toListPosition: 7)

        let posted = harness.notifier.posted
        #expect(posted.last?.id == "shortcut")
        #expect(posted.last?.title == "No account 7")
        #expect(posted.contains { $0.id == AppNotifications.switchId && $0.title.hasPrefix("Switched to Work") })
    }
}
