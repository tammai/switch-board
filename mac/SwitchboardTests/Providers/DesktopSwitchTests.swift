import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct DesktopSwitchTests {
    typealias Kit = DesktopHarness

    @Test func switchingWithClaudeClosedPutsTheTargetLoginInPlaceAndSavesTheOutgoingOne() async throws {
        let harness = try Kit()
        try await harness.standardSetup()

        try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)

        #expect(harness.liveLogin == Kit.loginB)
        #expect(Kit.files(in: harness.snapshotDir(Kit.idA)) == Kit.loginA)
        #expect(Kit.files(in: harness.snapshotDir(Kit.idB)) == Kit.loginB)
        #expect(try await harness.desktopActive() == Kit.idB)
        let events = try await harness.desktopEvents()
        #expect(events.count == 1)
        #expect(events.first?.via == .native)
        #expect(events.first?.result == .succeeded)
        #expect(events.first?.fromAccountId == Kit.idA)
        #expect(events.first?.toAccountId == Kit.idB)
        #expect(harness.app.recordedCalls == [.open])
    }

    @Test func switchingNeverTouchesOtherFilesInClaudesFolder() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        try await harness.provider.switchTo(accountId: Kit.idA, confirmed: false, origin: .switchboard)
        #expect(harness.otherFilesUntouched)
        #expect(harness.liveLogin == Kit.loginA)
    }

    @Test func switchingBackAndForthKeepsBothLogins() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        try await harness.provider.switchTo(accountId: Kit.idA, confirmed: false, origin: .switchboard)
        try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        #expect(harness.liveLogin == Kit.loginB)
        #expect(Kit.files(in: harness.snapshotDir(Kit.idA)) == Kit.loginA)
    }

    @Test func switchingToTheActiveAccountDoesNothing() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        try await harness.provider.switchTo(accountId: Kit.idA, confirmed: false, origin: .switchboard)
        #expect(harness.liveLogin == Kit.loginA)
        #expect(try await harness.desktopEvents().isEmpty)
        #expect(harness.app.recordedCalls.isEmpty)
    }

    @Test func anAccountWithoutASavedLoginIsRefused() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        try await harness.addAccount("acc-c")
        await #expect(throws: DesktopError.noSnapshot) {
            try await harness.provider.switchTo(accountId: "acc-c", confirmed: false, origin: .switchboard)
        }
        await #expect(throws: DesktopError.unknownAccount) {
            try await harness.provider.switchTo(accountId: "nobody", confirmed: false, origin: .switchboard)
        }
        #expect(harness.liveLogin == Kit.loginA)
    }

    @Test func aSecondOperationWhileOneRunsIsRefusedAsBusy() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        harness.app.running.mutate { $0 = true }
        let gate = Gate()
        harness.app.quitGate.mutate { $0 = gate }
        let provider = harness.provider
        let first = Task { try await provider.switchTo(accountId: Kit.idB, confirmed: true, origin: .switchboard) }
        for _ in 0..<1000 where await gate.waiting == 0 { try await Task.sleep(for: .milliseconds(5)) }
        guard await gate.waiting == 1 else {
            await gate.open()
            _ = try? await first.value
            Issue.record("the first switch never asked Claude to quit")
            return
        }

        await #expect(throws: DesktopError.busy) {
            try await provider.switchTo(accountId: Kit.idB, confirmed: true, origin: .switchboard)
        }
        await #expect(throws: DesktopError.busy) { try await provider.signInAnother(confirmed: true) }
        await gate.open()
        try await first.value
        #expect(harness.liveLogin == Kit.loginB)
    }
}
