import Foundation
import Testing
@testable import SwitchboardShared

private func mode(_ url: URL) throws -> Int? {
    try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
}

@Suite struct SafeFSBackupTests {
    @Test func anEditLeavesA0700TimestampedBackupOfTheOriginal() throws {
        let home = try TempHome()
        let rcFile = try home.write("export A=1\n", to: ".zshrc")
        let clock = FakeClock(Date(timeIntervalSince1970: 1_764_407_520.25)) // 2025-11-29 09:12:00.250 UTC
        let safeFS = SafeFS(root: home.root, clock: clock)

        let backup = try safeFS.installBlock("body", in: rcFile, previousBody: nil)

        #expect(backup.id == "20251129-091200-250")
        #expect(backup.folder.deletingLastPathComponent().path == home.root.backupsDir.path)
        #expect(try mode(backup.folder) == 0o700)
        #expect(FileManager.default.fileExists(atPath: backup.folder.appendingPathComponent("manifest.json").path))
        #expect(try safeFS.backups().map(\.id) == [backup.id])
    }

    @Test func restorePutsBackTheExactBytesAndMode() throws {
        let home = try TempHome()
        let original = Data("export A=1\nno newline at end".utf8)
        let rcFile = home.url.appendingPathComponent(".zshrc")
        try original.write(to: rcFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: rcFile.path)
        let safeFS = SafeFS(root: home.root, clock: FakeClock())

        let backup = try safeFS.backup([rcFile])
        try Data("clobbered".utf8).write(to: rcFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: rcFile.path)
        try safeFS.restore(backup)

        #expect(try Data(contentsOf: rcFile) == original)
        #expect(try mode(rcFile) == 0o640)
    }

    @Test func restoringABackupOfAnAbsentFileRemovesTheCreatedFile() throws {
        let home = try TempHome()
        let file = home.url.appendingPathComponent(".config/new.json")
        let safeFS = SafeFS(root: home.root, clock: FakeClock())

        let backup = try safeFS.backup([file])
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: file)
        try safeFS.restore(backup)

        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func onlyTheNewest20BackupsAreKept() throws {
        let home = try TempHome()
        let rcFile = try home.write("a", to: ".zshrc")
        let clock = FakeClock()
        let safeFS = SafeFS(root: home.root, clock: clock)

        var ids: [String] = []
        for _ in 0..<23 {
            ids.append(try safeFS.backup([rcFile]).id)
            clock.advance(by: 1)
        }

        #expect(try safeFS.backups().map(\.id) == Array(ids.suffix(20)))
        let folders = try FileManager.default.contentsOfDirectory(atPath: home.root.backupsDir.path)
        #expect(folders.count == 20)
    }

    @Test func twoBackupsInTheSameMillisecondGetDistinctFolders() throws {
        let home = try TempHome()
        let rcFile = try home.write("a", to: ".zshrc")
        let safeFS = SafeFS(root: home.root, clock: FakeClock())
        let first = try safeFS.backup([rcFile])
        let second = try safeFS.backup([rcFile])
        #expect(first.id != second.id)
        #expect(try safeFS.backups().count == 2)
    }
}
