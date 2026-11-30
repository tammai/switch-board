import Foundation
import Testing
@testable import SwitchboardShared

/// Review round 1: security SEC-001…009 and code CR-001…013.
@Suite struct DesktopReviewR1Tests {
    typealias Kit = DesktopHarness

    /// A home where a switch to B stopped right after `step`, as a kill then would leave it.
    func interrupted(at step: DesktopSwapStep) async throws -> Kit {
        let harness = try Kit()
        try await harness.standardSetup()
        let captured = LockedBox<TempHome?>(nil)
        let home = harness.home
        await harness.provider.setOnStep { current in
            guard current == step, captured.value == nil else { return }
            let copy = try TempHome()
            try FileManager.default.removeItem(at: copy.url)
            try FileManager.default.copyItem(at: home.url, to: copy.url)
            captured.mutate { $0 = copy }
        }
        try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        return try Kit(home: try #require(captured.value))
    }

    /// Every file under the Desktop backups folder, by content.
    func backedUpContents(_ harness: Kit) -> Set<String> {
        Set(Kit.files(in: harness.home.root.desktopBackupsDir).values)
    }

    // SEC-001 / CR-001
    @Test func everyOperationIsRefusedWhileAnUnfinishedOperationsJournalExists() async throws {
        let harness = try await interrupted(at: .itemMoved("Cookies"))
        harness.app.running.mutate { $0 = true }
        #expect(await harness.provider.recoverInterruptedOperation() == .waitingForClaude)
        let journal = try Data(contentsOf: harness.home.root.desktopJournalFile)
        let before = Kit.files(in: harness.home.url)

        await #expect(throws: DesktopError.unfinishedOperation) {
            try await harness.provider.switchTo(accountId: Kit.idA, confirmed: true, origin: .switchboard)
        }
        await #expect(throws: DesktopError.unfinishedOperation) {
            try await harness.provider.saveCurrentLogin(as: Kit.idB, confirmed: true)
        }
        await #expect(throws: DesktopError.unfinishedOperation) {
            try await harness.provider.signInAnother(confirmed: true)
        }
        #expect(try Data(contentsOf: harness.home.root.desktopJournalFile) == journal)
        #expect(Kit.files(in: harness.home.url) == before)
        #expect(harness.app.recordedCalls.isEmpty)
    }

    // SEC-002 / CR-002
    @Test func recoveryKeepsALoginSignedInAfterTheInterruptionInsteadOfDeletingIt() async throws {
        let harness = try await interrupted(at: .itemMoved("IndexedDB"))
        try Kit.write(["Cookies": "cookie-signed-in-later", "WebStorage/1/data": "web-later"], in: harness.dataDir)

        #expect(await harness.provider.recoverInterruptedOperation() == .restored)
        #expect(harness.liveLogin == Kit.loginA)
        #expect(backedUpContents(harness).isSuperset(of: ["cookie-signed-in-later", "web-later"]))
    }

    @Test func aRollbackKeepsWhatItTakesOutOfClaudesFolder() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let cookies = harness.dataDir.appendingPathComponent("Cookies")
        await harness.provider.setOnStep { step in
            if step == .itemCopied("Cookies") { try Data("corrupted-copy".utf8).write(to: cookies) }
        }
        await #expect(throws: DesktopError.verifyFailed) {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        }
        #expect(harness.liveLogin == Kit.loginA)
        #expect(backedUpContents(harness).contains("corrupted-copy"))
    }

    // SEC-003
    @Test func aSymlinkAtTheJournalPathIsNeverWrittenThrough() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let victim = harness.home.url.appendingPathComponent("victim.txt")
        try Data("keep me".utf8).write(to: victim)
        try FileManager.default.createSymbolicLink(at: harness.home.root.desktopJournalFile, withDestinationURL: victim)

        await #expect(throws: DesktopError.self) {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        }
        #expect(try String(contentsOf: victim, encoding: .utf8) == "keep me")
        #expect(harness.liveLogin == Kit.loginA)
    }

    // SEC-004 / CR-004 / UI-002
    @Test func savingOverAnotherSavedLoginKeepsTheOldOneInADesktopBackup() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        try await harness.provider.saveCurrentLogin(as: Kit.idB, confirmed: false)

        #expect(Kit.files(in: harness.snapshotDir(Kit.idB)) == Kit.loginA)
        #expect(backedUpContents(harness).isSuperset(of: Set(Kit.loginB.values)))
    }

    // SEC-006
    @Test func aJournalNamingAnAccountThatIsNotAPlainNameIsNeverActedOn() async throws {
        let harness = try await interrupted(at: .itemMoved("Cookies"))
        let journal = try JSONSerialization.jsonObject(with: Data(contentsOf: harness.home.root.desktopJournalFile))
        var object = try #require(journal as? [String: Any])
        object["activeAccountId"] = "../escape"
        try JSONSerialization.data(withJSONObject: object).write(to: harness.home.root.desktopJournalFile)
        let before = Kit.files(in: harness.dataDir)

        #expect(await harness.provider.recoverInterruptedOperation() == .unreadable)
        #expect(Kit.files(in: harness.dataDir) == before)
    }

    // SEC-007 / CR-003
    @Test func recoveryRefusesASymlinkedDataFolder() async throws {
        let harness = try await interrupted(at: .itemMoved("Cookies"))
        let real = harness.home.url.appendingPathComponent("real-claude")
        try FileManager.default.moveItem(at: harness.dataDir, to: real)
        try FileManager.default.createSymbolicLink(at: harness.dataDir, withDestinationURL: real)
        let before = Kit.files(in: real)

        #expect(await harness.provider.recoverInterruptedOperation() == .unreadable)
        #expect(Kit.files(in: real) == before)
        #expect(FileManager.default.fileExists(atPath: harness.home.root.desktopJournalFile.path))
    }

    // SEC-008 / CR-008
    @Test func leftoverTempCopiesInClaudesFolderAreRemoved() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let temp = harness.dataDir.appendingPathComponent(".Cookies.sbtmp-0000")
        try Data("partial secret copy".utf8).write(to: temp)

        try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        #expect(!FileManager.default.fileExists(atPath: temp.path))

        let interruptedHome = try await interrupted(at: .itemMoved("Cookies"))
        let leftover = interruptedHome.dataDir.appendingPathComponent(".Local Storage.sbtmp-1111")
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        #expect(await interruptedHome.provider.recoverInterruptedOperation() == .restored)
        #expect(!FileManager.default.fileExists(atPath: leftover.path))
    }

    // SEC-009 / FP-5
    @Test func anUnreadableLoginFolderIsRefusedAsAnUnknownShape() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let locked = harness.dataDir.appendingPathComponent("IndexedDB")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }

        do {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
            Issue.record("expected needsUpdate")
        } catch DesktopError.needsUpdate {
        }
        #expect(try await harness.desktopActive() == Kit.idA)
    }

    // CR-007
    @Test func aLoginClaudeWritesWhileQuittingIsCheckedAgainBeforeTheFirstWrite() async throws {
        let harness = try Kit()
        try Kit.write(Kit.otherFiles, in: harness.dataDir)
        try await harness.addSnapshot(Kit.idB, files: Kit.loginB)
        harness.app.running.mutate { $0 = true }
        let dataDir = harness.dataDir
        let app = harness.app
        // Claude writes its login as it quits: no saved account owns it.
        app.onRunningCheck.mutate {
            $0 = {
                let cookies = dataDir.appendingPathComponent("Cookies").path
                if !app.running.value, !FileManager.default.fileExists(atPath: cookies) {
                    try? Kit.write(["Cookies": "written-on-quit"], in: dataDir)
                }
            }
        }

        await #expect(throws: DesktopError.currentLoginNotSaved) {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: true, origin: .switchboard)
        }
        #expect(harness.liveLogin == ["Cookies": "written-on-quit"])
    }

    // CR-009
    @Test func aStoreRefusalAfterTheCopyPutsTheLoginBackAndSaysSo() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let database = harness.home.root.databaseFile.path
        await harness.provider.setOnStep { step in
            guard step == .itemCopied("Cookies") else { return }
            try SQLiteTestDB.exec(database, "PRAGMA foreign_keys = OFF; DELETE FROM account WHERE id = 'acc-b';")
        }

        await #expect(throws: DesktopError.storeFailed) {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        }
        #expect(harness.liveLogin == Kit.loginA)
        #expect(try await harness.desktopActive() == Kit.idA)
        #expect(!FileManager.default.fileExists(atPath: harness.home.root.desktopJournalFile.path))
    }

    // CR-013
    @Test func claudeIsReopenedWhenAnOperationFailsAfterQuittingIt() async throws {
        let harness = try Kit()
        try Kit.write(Kit.loginA, in: harness.dataDir)
        try await harness.addAccount("acc-x")
        try FileManager.default.createDirectory(at: harness.home.root.appSupportDir, withIntermediateDirectories: true)
        try Data("a file where the snapshots folder belongs".utf8).write(to: harness.home.root.desktopSnapshotsDir)
        harness.app.running.mutate { $0 = true }

        await #expect(throws: DesktopError.self) {
            try await harness.provider.saveCurrentLogin(as: "acc-x", confirmed: true)
        }
        #expect(harness.app.recordedCalls == [.quit, .open])
    }
}
