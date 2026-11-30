import Foundation
import Testing
@testable import SwitchboardShared

// Contract A7.2–A7.3: *Switch Code to account N*.
@MainActor
@Suite struct AppShortcutTests {
    /// A launched model listing System default, Work and Personal.
    private func threeAccounts() async throws -> AppHarness {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)
        try await harness.addAccount("acc-a", label: "Work")
        harness.clock.advance(by: 1)
        try await harness.addAccount("acc-b", label: "Personal")
        await harness.model.reload()
        return harness
    }

    @Test func accountTwoSwitchesCodeToTheSecondRowWithTheShortcutOrigin() async throws {
        let harness = try await threeAccounts()
        let rows = harness.model.accounts.map(\.id)
        #expect(rows == [Account.systemId, "acc-a", "acc-b"])

        await harness.model.switchCode(toListPosition: 2)

        let state = try await harness.vault.activeState(.code)
        #expect(state?.accountId == "acc-a")
        #expect(state?.changedBy == .shortcut)
        if try await harness.vault.activeState(.code) != nil { await harness.model.outcomesHandled(atLeast: 1) }
    }

    @Test func aHiddenAccountIsNotCounted() async throws {
        let harness = try await threeAccounts()
        var work = try #require(try await harness.vault.account(id: "acc-a"))
        work.removedInOrca = true
        try await harness.vault.save(work)
        await harness.model.reload()

        await harness.model.switchCode(toListPosition: 2)

        #expect(try await harness.vault.activeState(.code)?.accountId == "acc-b")
        if try await harness.vault.activeState(.code) != nil { await harness.model.outcomesHandled(atLeast: 1) }
    }

    @Test func aShortcutSwitchPostsTheSwitchedNotification() async throws {
        let harness = try await threeAccounts()

        await harness.model.switchCode(toListPosition: 3)
        // The provider stores the state before it returns; wait for the outcome only when a switch happened.
        if try await harness.vault.activeState(.code) != nil { await harness.model.outcomesHandled(atLeast: 1) }

        let last = try #require(harness.notifier.posted.last)
        #expect(last.id == "switch")
        #expect(last.title.hasPrefix("Switched to Personal"))
    }

    @Test func aPositionPastTheListSwitchesNothingAndSaysSo() async throws {
        let harness = try await threeAccounts()

        await harness.model.switchCode(toListPosition: 7)

        #expect(try await harness.vault.recentSwitchEvents().isEmpty)
        #expect(try await harness.vault.activeState(.code) == nil)
        let last = try #require(harness.notifier.posted.last)
        #expect(last.id == "shortcut")
        #expect(last.title == "No account 7")
        #expect(last.body == "Switchboard lists 3 accounts.")
    }
}
