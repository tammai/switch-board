import Foundation
import Testing
@testable import SwitchboardShared

/// Review round 2: security SEC-010, SEC-011, SEC-007; code R2-1, R2-3, R2-6.
@Suite struct DesktopReviewR2Tests {
    typealias Kit = DesktopHarness

    // SEC-010 / R2-2
    @Test func whenTheOldSnapshotCantBeKeptTheSaveIsRefusedAndTheOldSnapshotStays() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let root = harness.home.root
        try FileManager.default.createDirectory(at: root.appSupportDir, withIntermediateDirectories: true)
        try Data("a file where the backups folder belongs".utf8).write(to: root.desktopBackupsDir)

        await #expect(throws: DesktopError.self) {
            try await harness.provider.saveCurrentLogin(as: Kit.idB, confirmed: false)
        }
        #expect(Kit.files(in: harness.snapshotDir(Kit.idB)) == Kit.loginB)
        #expect(try await harness.desktopActive() == Kit.idA)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: root.desktopSnapshotsDir.path)
        #expect(Set(leftovers) == [Kit.idA, Kit.idB])
    }

    // SEC-011
    @Test func keepingTheOldSnapshotNeverWritesThroughALinkPlantedInIt() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let victim = harness.home.url.appendingPathComponent("victim.txt")
        try Data("keep me".utf8).write(to: victim)
        try FileManager.default.createSymbolicLink(
            at: harness.snapshotDir(Kit.idB).appendingPathComponent("manifest.json"), withDestinationURL: victim)

        try await harness.provider.saveCurrentLogin(as: Kit.idB, confirmed: false)

        #expect(try String(contentsOf: victim, encoding: .utf8) == "keep me")
        #expect(Kit.files(in: harness.snapshotDir(Kit.idB)) == Kit.loginA)
    }

    // SEC-007 / R2-6
    @Test func recoveryRefusesABackupFolderThatIsASymlink() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let captured = LockedBox<TempHome?>(nil)
        let home = harness.home
        await harness.provider.setOnStep { step in
            guard step == .outgoingSaved, captured.value == nil else { return }
            let copy = try TempHome()
            try FileManager.default.removeItem(at: copy.url)
            try FileManager.default.copyItem(at: home.url, to: copy.url)
            captured.mutate { $0 = copy }
        }
        try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        let crashed = try Kit(home: try #require(captured.value))
        let backups = crashed.home.root.desktopBackupsDir
        let name = try #require(try FileManager.default.contentsOfDirectory(atPath: backups.path).first)
        let elsewhere = crashed.home.url.appendingPathComponent("elsewhere")
        try FileManager.default.moveItem(at: backups.appendingPathComponent(name), to: elsewhere)
        try FileManager.default.createSymbolicLink(at: backups.appendingPathComponent(name),
                                                   withDestinationURL: elsewhere)
        let before = Kit.files(in: crashed.dataDir)

        #expect(await crashed.provider.recoverInterruptedOperation() == .unreadable)
        #expect(Kit.files(in: crashed.dataDir) == before)
    }

    // R2-1
    @Test func aSignInWhoseJournalCantBeRemovedSaysSo() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let folder = harness.home.root.appSupportDir
        await harness.provider.setOnStep { step in
            if step == .outgoingSaved {
                try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
            }
        }
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }

        await #expect(throws: DesktopError.journalNotRemoved) {
            try await harness.provider.signInAnother(confirmed: false)
        }
        #expect(harness.app.recordedCalls == [.open])
    }

    // R2-3
    @Test func claudeIsNotReopenedOnAHalfRestoredFolder() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        harness.app.running.mutate { $0 = true }
        let root = harness.home.root
        let cookies = harness.dataDir.appendingPathComponent("Cookies")
        await harness.provider.setOnStep { step in
            guard step == .itemCopied("Cookies") else { return }
            try Data("corrupted".utf8).write(to: cookies)
            let backup = try FileManager.default.contentsOfDirectory(atPath: root.desktopBackupsDir.path)
                .filter { !$0.hasPrefix(".") }.sorted().last ?? ""
            try FileManager.default.removeItem(at: root.desktopBackupsDir
                .appendingPathComponent(backup).appendingPathComponent("Local Storage"))
        }

        do {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: true, origin: .switchboard)
            Issue.record("expected restoreFailed")
        } catch DesktopError.restoreFailed {
        }
        #expect(harness.app.recordedCalls == [.quit])
    }
}
