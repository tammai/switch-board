import Foundation
import Testing
@testable import SwitchboardShared

private func text(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

private func mode(_ url: URL) throws -> Int? {
    try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
}

private struct Tamper: Error {}

@Suite struct SafeFSRecoveryTests {
    // MARK: Uninstall after the install backup rotated out

    @Test func uninstallingABlockStillWorksAfterItsBackupRotatedOut() throws {
        let home = try TempHome()
        let rcFile = home.url.appendingPathComponent(".zshrc")
        let other = try home.write("x", to: "other")
        let clock = FakeClock()
        let safeFS = SafeFS(root: home.root, clock: clock)
        let install = try safeFS.installBlock("ours", in: rcFile, previousBody: nil)
        for index in 0..<21 {
            clock.advance(by: 1)
            try safeFS.installBlock("b\(index)", in: other, previousBody: index == 0 ? nil : "b\(index - 1)")
        }
        #expect(!FileManager.default.fileExists(atPath: install.folder.path))

        try safeFS.uninstallBlock(in: rcFile, expectedBody: "ours", installBackup: install)

        #expect(try text(rcFile).isEmpty)
    }

    @Test func removingAnOwnedKeyStillWorksAfterItsBackupRotatedOut() throws {
        let home = try TempHome()
        let settings = try home.write("{\"model\":\"opus\"}", to: ".claude/settings.json")
        let other = try home.write("x", to: "other")
        let clock = FakeClock()
        let safeFS = SafeFS(root: home.root, clock: clock)
        let install = try safeFS.setOwnedKey(["env", "X"], to: .string("/p"), in: settings, previous: nil)
        for index in 0..<21 {
            clock.advance(by: 1)
            try safeFS.installBlock("b\(index)", in: other, previousBody: index == 0 ? nil : "b\(index - 1)")
        }

        try safeFS.removeOwnedKey(["env", "X"], in: settings, expected: .string("/p"), installBackup: install)

        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: String]
        #expect(object == ["model": "opus"])
    }

    @Test func aCorruptInstallManifestIsStillRefused() throws {
        let home = try TempHome()
        let rcFile = try home.write("a\n", to: ".zshrc")
        let safeFS = SafeFS(root: home.root, clock: FakeClock())
        let install = try safeFS.installBlock("ours", in: rcFile, previousBody: nil)
        try Data("garbage".utf8).write(to: install.folder.appendingPathComponent("manifest.json"))
        try Data("# >>> switchboard >>>\nours\n# <<< switchboard <<<\n".utf8).write(to: rcFile)

        #expect(throws: SafeFSError.backupUnreadable) {
            try safeFS.uninstallBlock(in: rcFile, expectedBody: "ours", installBackup: install)
        }
    }

    // MARK: Verify and auto-restore (C3.4)

    @Test func aWriteThatDoesNotReadBackIsRolledBackAndReported() throws {
        let home = try TempHome()
        let rcFile = try home.write("export A=1\n", to: ".zshrc")
        var safeFS = SafeFS(root: home.root, clock: FakeClock())
        safeFS.afterWrite = { url in try Data("mangled".utf8).write(to: url) }

        #expect(throws: SafeFSError.verifyFailed) { try safeFS.installBlock("ours", in: rcFile, previousBody: nil) }
        #expect(try text(rcFile) == "export A=1\n")
    }

    @Test func aFailedRollbackIsReportedNotSwallowed() throws {
        let home = try TempHome()
        let rcFile = try home.write("export A=1\n", to: ".zshrc")
        var safeFS = SafeFS(root: home.root, clock: FakeClock())
        let backupsDir = home.root.backupsDir
        safeFS.afterWrite = { _ in
            try FileManager.default.removeItem(at: backupsDir)
            throw Tamper()
        }

        var reported: SafeFSError?
        do {
            try safeFS.installBlock("ours", in: rcFile, previousBody: nil)
        } catch {
            reported = error as? SafeFSError
        }
        guard case .restoreFailed(let backupID)? = reported else {
            Issue.record("expected restoreFailed, got \(String(describing: reported))")
            return
        }
        #expect(!backupID.isEmpty)
    }

    // MARK: Symlinks

    @Test func restoringASymlinkedFileKeepsItsTargetsModeAndTheLink() throws {
        let home = try TempHome()
        let real = try home.write("secret rc\n", to: "dotfiles/zshrc")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: real.path)
        let link = home.url.appendingPathComponent(".zshrc")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let safeFS = SafeFS(root: home.root, clock: FakeClock())

        let backup = try safeFS.backup([link])
        try Data("changed".utf8).write(to: real)
        try safeFS.restore(backup)

        #expect(try mode(real) == 0o600)
        #expect(try text(real) == "secret rc\n")
        #expect(try FileManager.default.attributesOfItem(atPath: link.path)[.type] as? FileAttributeType
                    == .typeSymbolicLink)
    }

    @Test func aDanglingSymlinkIsWrittenAtItsTargetAndTheLinkStays() throws {
        let home = try TempHome()
        let link = home.url.appendingPathComponent(".zshrc")
        try FileManager.default.createDirectory(at: home.url.appendingPathComponent("dotfiles"),
                                                withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "dotfiles/zshrc")

        try SafeFS.atomicWrite(Data("new".utf8), to: link)

        #expect(try FileManager.default.attributesOfItem(atPath: link.path)[.type] as? FileAttributeType
                    == .typeSymbolicLink)
        #expect(try text(home.url.appendingPathComponent("dotfiles/zshrc")) == "new")
    }

    @Test func uninstallThroughADanglingSymlinkRemovesTheCreatedTargetAndKeepsTheLink() throws {
        let home = try TempHome()
        let link = home.url.appendingPathComponent(".zshrc")
        let target = home.url.appendingPathComponent("dotfiles/zshrc")
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "dotfiles/zshrc")
        let safeFS = SafeFS(root: home.root, clock: FakeClock())

        let install = try safeFS.installBlock("ours", in: link, previousBody: nil)
        #expect(try text(target).contains("ours"))
        try safeFS.uninstallBlock(in: link, expectedBody: "ours", installBackup: install)

        #expect(!FileManager.default.fileExists(atPath: target.path))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == "dotfiles/zshrc")
    }

    @Test func restoringABackupTakenThroughADanglingSymlinkKeepsTheLink() throws {
        let home = try TempHome()
        let link = home.url.appendingPathComponent(".zshrc")
        let target = home.url.appendingPathComponent("dotfiles/zshrc")
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "dotfiles/zshrc")
        let safeFS = SafeFS(root: home.root, clock: FakeClock())

        let backup = try safeFS.backup([link])
        try SafeFS.atomicWrite(Data("created".utf8), to: link)
        try safeFS.restore(backup)

        #expect(!FileManager.default.fileExists(atPath: target.path))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == "dotfiles/zshrc")
    }

    @Test func aSymlinkLoopIsRefusedAndTheLinksStay() throws {
        let home = try TempHome()
        let first = home.url.appendingPathComponent("a")
        let second = home.url.appendingPathComponent("b")
        try FileManager.default.createSymbolicLink(atPath: first.path, withDestinationPath: "b")
        try FileManager.default.createSymbolicLink(atPath: second.path, withDestinationPath: "a")

        #expect(throws: SafeFSError.self) { try SafeFS.atomicWrite(Data("x".utf8), to: first) }

        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: first.path)) == "b")
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: second.path)) == "a")
    }

    @Test func anEditThroughASymlinkLoopIsRefusedAndTheRollbackKeepsTheLinks() throws {
        let home = try TempHome()
        let first = home.url.appendingPathComponent(".zshrc")
        let second = home.url.appendingPathComponent(".zshrc2")
        try FileManager.default.createSymbolicLink(atPath: first.path, withDestinationPath: ".zshrc2")
        try FileManager.default.createSymbolicLink(atPath: second.path, withDestinationPath: ".zshrc")

        #expect(throws: SafeFSError.self) {
            try SafeFS(root: home.root, clock: FakeClock()).installBlock("ours", in: first, previousBody: nil)
        }

        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: first.path)) == ".zshrc2")
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: second.path)) == ".zshrc")
    }

    // MARK: Manifest trust (restore)

    @Test func restoreRefusesAManifestWithAPathTraversingStoredName() throws {
        let home = try TempHome()
        let rcFile = try home.write("a", to: ".zshrc")
        let safeFS = SafeFS(root: home.root, clock: FakeClock())
        let backup = try safeFS.backup([rcFile])
        let manifest = "{\"files\":[{\"path\":\"\(rcFile.path)\",\"existed\":true,"
            + "\"stored\":\"../../x\",\"mode\":420}]}"
        try Data(manifest.utf8).write(to: backup.folder.appendingPathComponent("manifest.json"))

        #expect(throws: SafeFSError.backupUnreadable) { try safeFS.restore(backup) }
        #expect(try text(rcFile) == "a")
    }

    @Test func restoreNeverRemovesAFolderForAFileThatDidNotExist() throws {
        let home = try TempHome()
        let target = home.url.appendingPathComponent("conf")
        let safeFS = SafeFS(root: home.root, clock: FakeClock())
        let backup = try safeFS.backup([target])
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)

        #expect(throws: SafeFSError.self) { try safeFS.restore(backup) }
        #expect(FileManager.default.fileExists(atPath: target.path))
    }

    @Test func aBackupFolderWithoutAManifestIsNotListed() throws {
        let home = try TempHome()
        let safeFS = SafeFS(root: home.root, clock: FakeClock())
        let incomplete = home.root.backupsDir.appendingPathComponent("20200101-000000-000")
        try FileManager.default.createDirectory(at: incomplete, withIntermediateDirectories: true)
        #expect(try safeFS.backups().isEmpty)
    }

    // MARK: Line endings and bodies

    @Test func aCRLFFileGetsTheNewlineLayoutAndRestoresExactly() throws {
        let home = try TempHome()
        let original = "export A=1\r\n"
        let rcFile = try home.write(original, to: ".bashrc")
        let safeFS = SafeFS(root: home.root, clock: FakeClock())

        let install = try safeFS.installBlock("ours", in: rcFile, previousBody: nil)
        #expect(try text(rcFile) == original + "# >>> switchboard >>>\nours\n# <<< switchboard <<<\n")
        try safeFS.uninstallBlock(in: rcFile, expectedBody: "ours", installBackup: install)
        #expect(try Data(contentsOf: rcFile) == Data(original.utf8))
    }

    @Test func markersFollowedByCRLFAreRecognised() throws {
        let home = try TempHome()
        let rcFile = try home.write("# >>> switchboard >>>\r\nours\r\n# <<< switchboard <<<\r\n", to: ".bashrc")
        #expect(try SafeFS(root: home.root, clock: FakeClock()).blockBody(in: rcFile) != nil)
    }

    @Test func aBodyContainingAMarkerIsRefused() throws {
        let home = try TempHome()
        let rcFile = try home.write("a\n", to: ".zshrc")
        #expect(throws: SafeFSError.malformedBlock) {
            try SafeFS(root: home.root, clock: FakeClock())
                .installBlock("x\n# <<< switchboard <<<\ny", in: rcFile, previousBody: nil)
        }
        #expect(try text(rcFile) == "a\n")
    }

    // MARK: JSON numbers

    @Test func largeIntegersInOtherKeysSurviveAnOwnedKeyEdit() throws {
        let home = try TempHome()
        let settings = try home.write("{\"big\": 9007199254740993}", to: "settings.json")
        try SafeFS(root: home.root, clock: FakeClock()).setOwnedKey(["x"], to: .string("y"), in: settings,
                                                                    previous: nil)
        #expect(try text(settings).contains("9007199254740993"))
    }

    @Test func aWholeNumberWrittenAsADoubleCanBeRemovedAgain() throws {
        let home = try TempHome()
        let settings = try home.write("{\"a\": 1}", to: "settings.json")
        let safeFS = SafeFS(root: home.root, clock: FakeClock())
        let install = try safeFS.setOwnedKey(["n"], to: .number(5), in: settings, previous: nil)
        #expect(try safeFS.ownedValue(["n"], in: settings) == .number(5))
        try safeFS.removeOwnedKey(["n"], in: settings, expected: .number(5), installBackup: install)
        #expect(try text(settings) == "{\"a\": 1}")
        #expect(JSONValue.integer(5) == .number(5))
        #expect(JSONValue.integer(5) != .number(5.5))
    }
}
