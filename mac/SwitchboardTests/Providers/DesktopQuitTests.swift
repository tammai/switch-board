import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct DesktopQuitTests {
    typealias Kit = DesktopHarness

    @Test func anUnconfirmedSwitchWhileClaudeRunsIsRefusedWithoutQuittingOrWriting() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        harness.app.running.mutate { $0 = true }

        await #expect(throws: DesktopError.needsConfirmation) {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        }
        #expect(harness.app.recordedCalls.isEmpty)
        #expect(harness.app.running.value)
        #expect(harness.liveLogin == Kit.loginA)
        #expect(try await harness.desktopActive() == Kit.idA)
        #expect(!FileManager.default.fileExists(atPath: harness.home.root.desktopBackupsDir.path))
    }

    @Test func aConfirmedSwitchQuitsClaudeFirstAndOpensItAfter() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        harness.app.running.mutate { $0 = true }
        let liveAtQuit = LockedBox<[String: String]?>(nil)
        let dataDir = harness.dataDir
        harness.app.onRunningCheck.mutate { $0 = { liveAtQuit.mutate { $0 = Kit.loginOnly(Kit.files(in: dataDir)) } } }

        try await harness.provider.switchTo(accountId: Kit.idB, confirmed: true, origin: .switchboard)

        #expect(harness.app.recordedCalls == [.quit, .open])
        #expect(liveAtQuit.value == Kit.loginA)
        #expect(harness.liveLogin == Kit.loginB)
    }

    @Test func claudeThatDoesNotExitWithinThirtySecondsRefusesTheSwitchAndIsNeverForced() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        harness.app.running.mutate { $0 = true }
        harness.app.exitsOnQuit.mutate { $0 = false }
        let start = harness.clock.now()

        await #expect(throws: DesktopError.quitTimedOut) {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: true, origin: .switchboard)
        }
        #expect(harness.clock.now().timeIntervalSince(start) >= 30)
        #expect(harness.app.recordedCalls == [.quit])
        #expect(harness.app.running.value)
        #expect(harness.liveLogin == Kit.loginA)
        #expect(try await harness.desktopActive() == Kit.idA)
        #expect(try await harness.desktopEvents().isEmpty)
    }

    @Test func claudeRelaunchedBeforeTheFirstWriteRefusesWithNothingWritten() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        harness.app.running.mutate { $0 = true }
        let app = harness.app
        let checks = LockedBox(0)
        // Running at the first check, gone after the quit, back again at the check before the first write.
        app.onRunningCheck.mutate {
            $0 = {
                checks.mutate { $0 += 1 }
                if checks.value >= 3 { app.running.mutate { $0 = true } }
            }
        }

        await #expect(throws: DesktopError.claudeRunning) {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: true, origin: .switchboard)
        }
        #expect(harness.liveLogin == Kit.loginA)
        #expect(try await harness.desktopActive() == Kit.idA)
        #expect(!FileManager.default.fileExists(atPath: harness.home.root.desktopJournalFile.path))
    }
}
