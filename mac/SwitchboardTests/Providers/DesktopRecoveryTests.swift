import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct DesktopRecoveryTests {
    typealias Kit = DesktopHarness

    /// Copies the whole temp home as it is at a step, as a kill right then would leave it.
    final class Captures: @unchecked Sendable {
        let homes = LockedBox<[(DesktopSwapStep, TempHome)]>([])

        func capture(_ step: DesktopSwapStep, from home: TempHome) throws {
            let copy = try TempHome()
            try FileManager.default.removeItem(at: copy.url)
            try FileManager.default.copyItem(at: home.url, to: copy.url)
            homes.mutate { $0.append((step, copy)) }
        }
    }

    func capturedSwap(_ operation: @escaping @Sendable (DesktopProvider) async throws -> Void) async throws
        -> [(DesktopSwapStep, TempHome)] {
        let harness = try Kit()
        try await harness.standardSetup()
        try Kit.write(["Cookies": "older-a"], in: harness.home.root.desktopPreviousDir.appendingPathComponent(Kit.idA))
        let captures = Captures()
        let home = harness.home
        await harness.provider.setOnStep { step in try captures.capture(step, from: home) }
        try await operation(harness.provider)
        return captures.homes.value
    }

    @Test func aSwitchKilledAtAnyStepIsRestoredAtTheNextLaunch() async throws {
        let homes = try await capturedSwap {
            try await $0.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        }
        #expect(homes.count >= 8)
        for (step, home) in homes where step != .journalRemoved {
            let harness = try Kit(home: home)
            let result = await harness.provider.recoverInterruptedOperation()
            #expect(result == .restored, "at \(step)")
            #expect(harness.liveLogin == Kit.loginA, "at \(step)")
            #expect(harness.otherFilesUntouched, "at \(step)")
            #expect(try await harness.desktopActive() == Kit.idA, "at \(step)")
            #expect(!FileManager.default.fileExists(atPath: home.root.desktopJournalFile.path), "at \(step)")
            #expect(try await harness.desktopEvents().first?.result == .restored, "at \(step)")
            expectOutgoingUntouched(harness, at: step)
        }
    }

    /// D2.4: after recovery, A's snapshot and its previous copy are as before the operation.
    private func expectOutgoingUntouched(_ harness: Kit, at step: DesktopSwapStep) {
        #expect(Kit.files(in: harness.snapshotDir(Kit.idA)) == ["Cookies": "stale-a"], "at \(step)")
        let previous = harness.home.root.desktopPreviousDir.appendingPathComponent(Kit.idA)
        #expect(Kit.files(in: previous) == ["Cookies": "older-a"], "at \(step)")
    }

    @Test func aSignInAnotherKilledAtAnyStepIsRestoredAtTheNextLaunch() async throws {
        let homes = try await capturedSwap { try await $0.signInAnother(confirmed: false) }
        #expect(!homes.isEmpty)
        for (step, home) in homes where step != .journalRemoved {
            let harness = try Kit(home: home)
            #expect(await harness.provider.recoverInterruptedOperation() == .restored, "at \(step)")
            #expect(harness.liveLogin == Kit.loginA, "at \(step)")
            #expect(try await harness.desktopActive() == Kit.idA, "at \(step)")
            expectOutgoingUntouched(harness, at: step)
        }
    }

    @Test func withClaudeRunningRecoveryWritesNothingAndKeepsTheJournal() async throws {
        let homes = try await capturedSwap {
            try await $0.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        }
        let (_, home) = try #require(homes.first { $0.0 == .itemMoved("Cookies") })
        let harness = try Kit(home: home)
        harness.app.running.mutate { $0 = true }
        let before = Kit.files(in: harness.dataDir)

        #expect(await harness.provider.recoverInterruptedOperation() == .waitingForClaude)
        #expect(Kit.files(in: harness.dataDir) == before)
        #expect(FileManager.default.fileExists(atPath: home.root.desktopJournalFile.path))
    }

    @Test func aJournalThatDoesNotParseIsLeftInPlace() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        try Data("{ not json".utf8).write(to: harness.home.root.desktopJournalFile)

        #expect(await harness.provider.recoverInterruptedOperation() == .unreadable)
        #expect(harness.liveLogin == Kit.loginA)
        #expect(FileManager.default.fileExists(atPath: harness.home.root.desktopJournalFile.path))
    }

    @Test func noJournalMeansNothingToDo() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        #expect(await harness.provider.recoverInterruptedOperation() == .nothing)
        #expect(harness.liveLogin == Kit.loginA)
    }
}
