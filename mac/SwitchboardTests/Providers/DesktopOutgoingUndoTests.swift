import Foundation
import Testing
@testable import SwitchboardShared

// Contract D2.4, D4.2: undoing an outgoing save is exact, rerunnable and only for the operation's own account.
@Suite struct DesktopOutgoingUndoTests {
    typealias Kit = DesktopHarness

    private func previousDir(_ harness: Kit, _ id: String) -> URL {
        harness.home.root.desktopPreviousDir.appendingPathComponent(id)
    }

    /// A switch to B whose home is copied when `kill` is reported, as a crash there would leave it.
    private func killed(_ harness: Kit, at kill: @escaping @Sendable (DesktopSwapStep) -> Bool) async throws -> Kit {
        let captured = LockedBox<TempHome?>(nil)
        let home = harness.home
        await harness.provider.setOnStep { step in
            guard kill(step), captured.value == nil else { return }
            let copy = try TempHome()
            try FileManager.default.removeItem(at: copy.url)
            try FileManager.default.copyItem(at: home.url, to: copy.url)
            captured.mutate { $0 = copy }
        }
        try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        return try Kit(home: try #require(captured.value))
    }

    private func outgoingRecord(_ harness: Kit) throws -> URL {
        let backups = harness.home.root.desktopBackupsDir
        let name = try #require(try FileManager.default.contentsOfDirectory(atPath: backups.path)
            .first { !$0.hasPrefix(".") })
        return backups.appendingPathComponent(name).appendingPathComponent("outgoing.json")
    }

    @Test func undoLeavesThePreviousCopyAloneWhenTheAccountHadNoSnapshot() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        try FileManager.default.removeItem(at: harness.snapshotDir(Kit.idA))
        try Kit.write(["Cookies": "older-a"], in: previousDir(harness, Kit.idA))
        await harness.provider.setOnStep { step in
            if step == .outgoingSaved { throw DesktopError.ioFailure("test: failed after the save") }
        }

        await #expect(throws: (any Error).self) {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        }

        #expect(!FileManager.default.fileExists(atPath: harness.snapshotDir(Kit.idA).path))
        #expect(Kit.files(in: previousDir(harness, Kit.idA)) == ["Cookies": "older-a"])
        #expect(harness.liveLogin == Kit.loginA)
    }

    @Test func aRecordNamingAnotherAccountIsRefusedAndTouchesNothing() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let crashed = try await killed(harness) { $0 == .outgoingSaved }
        let record = try outgoingRecord(crashed)
        let forged = try #require(String(data: try Data(contentsOf: record), encoding: .utf8))
            .replacingOccurrences(of: Kit.idA, with: Kit.idB)
        try Data(forged.utf8).write(to: record)
        let snapshotB = Kit.files(in: crashed.snapshotDir(Kit.idB))

        #expect(await crashed.provider.recoverInterruptedOperation() == .unreadable)

        #expect(Kit.files(in: crashed.snapshotDir(Kit.idB)) == snapshotB)
    }

    @Test func recoveryFinishesAnUndoThatWasKilledPartWay() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        try Kit.write(["Cookies": "older-a"], in: previousDir(harness, Kit.idA))
        let crashed = try await killed(harness) { $0 == .outgoingSaved }
        // The first undo step ran (the new snapshot set aside) before a second kill.
        let save = try JSONDecoder().decode(OutgoingSave.self, from: try Data(contentsOf: try outgoingRecord(crashed)))
        try FileManager.default.moveItem(at: crashed.snapshotDir(Kit.idA),
                                         to: crashed.home.root.desktopSnapshotsDir.appendingPathComponent(save.aside))

        #expect(await crashed.provider.recoverInterruptedOperation() == .restored)

        #expect(Kit.files(in: crashed.snapshotDir(Kit.idA)) == ["Cookies": "stale-a"])
        #expect(Kit.files(in: previousDir(crashed, Kit.idA)) == ["Cookies": "older-a"])
        #expect(crashed.liveLogin == Kit.loginA)
    }

    @Test func aRollbackWhoseUndoFailsStillPutsTheLiveLoginBackAndKeepsTheJournal() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let previousRoot = harness.home.root.desktopPreviousDir
        let elsewhere = harness.home.url.appendingPathComponent("elsewhere")
        await harness.provider.setOnStep { step in
            guard step == .outgoingMovedAside else { return }
            try FileManager.default.moveItem(at: previousRoot, to: elsewhere)
            try FileManager.default.createSymbolicLink(at: previousRoot, withDestinationURL: elsewhere)
            throw DesktopError.ioFailure("test: save failed")
        }

        await #expect {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        } throws: { error in
            if case DesktopError.restoreFailed = error { true } else { false }
        }

        #expect(harness.liveLogin == Kit.loginA)
        #expect(try await harness.desktopActive() == Kit.idA)
        #expect(FileManager.default.fileExists(atPath: harness.home.root.desktopJournalFile.path))
    }

    @Test func launchRemovesCopiesAFinishedSwitchLeftBehind() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let older = harness.home.root.desktopPreviousDir.appendingPathComponent(".acc-a.old-left")
        let aside = harness.home.root.desktopSnapshotsDir.appendingPathComponent(".acc-a.sbtmp-left")
        try Kit.write(["Cookies": "left"], in: older)
        try Kit.write(["Cookies": "left"], in: aside)

        #expect(await harness.provider.recoverInterruptedOperation() == .nothing)

        #expect(!FileManager.default.fileExists(atPath: older.path))
        #expect(!FileManager.default.fileExists(atPath: aside.path))
        #expect(Kit.files(in: harness.snapshotDir(Kit.idA)) == ["Cookies": "stale-a"])
    }
}
