import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct DesktopRestoreTests {
    typealias Kit = DesktopHarness

    @Test func aLoginThatDoesNotReadBackIsReplacedByThePreviousOne() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let cookies = harness.dataDir.appendingPathComponent("Cookies")
        await harness.provider.setOnStep { step in
            if step == .itemCopied("Cookies") { try Data("corrupted".utf8).write(to: cookies) }
        }

        await #expect(throws: DesktopError.verifyFailed) {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        }
        #expect(harness.liveLogin == Kit.loginA)
        #expect(harness.otherFilesUntouched)
        #expect(try await harness.desktopActive() == Kit.idA)
        #expect(try await harness.desktopEvents().first?.result == .restored)
        #expect(harness.app.recordedCalls == [.open])
        #expect(!FileManager.default.fileExists(atPath: harness.home.root.desktopJournalFile.path))
    }

    @Test func aCopyErrorAlsoPutsThePreviousLoginBack() async throws {
        struct DiskFull: Error {}
        let harness = try Kit()
        try await harness.standardSetup()
        await harness.provider.setOnStep { step in
            if step == .itemCopied("config.json") { throw DiskFull() }
        }

        await #expect(throws: DesktopError.self) {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        }
        #expect(harness.liveLogin == Kit.loginA)
        #expect(try await harness.desktopActive() == Kit.idA)
        #expect(try await harness.desktopEvents().first?.result == .restored)
    }

    @Test func whenPuttingBackFailsTooTheErrorNamesTheKeptBackup() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let root = harness.home.root
        let cookies = harness.dataDir.appendingPathComponent("Cookies")
        await harness.provider.setOnStep { step in
            guard step == .itemCopied("Cookies") else { return }
            try Data("corrupted".utf8).write(to: cookies)
            // The backup loses an item, so moving it back can't succeed.
            let backup = try FileManager.default.contentsOfDirectory(atPath: root.desktopBackupsDir.path)
                .filter { !$0.hasPrefix(".") }.sorted().last ?? ""
            try FileManager.default.removeItem(at: root.desktopBackupsDir
                .appendingPathComponent(backup).appendingPathComponent("Local Storage"))
        }

        var thrown: DesktopError?
        do {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        } catch let error as DesktopError {
            thrown = error
        }
        guard case .restoreFailed(let backupID)? = thrown else {
            Issue.record("expected restoreFailed, got \(String(describing: thrown))")
            return
        }
        let kept = root.desktopBackupsDir.appendingPathComponent(backupID)
        #expect(FileManager.default.fileExists(atPath: kept.appendingPathComponent("Cookies").path))
        #expect(FileManager.default.fileExists(atPath: root.desktopJournalFile.path))
        #expect(try await harness.desktopActive() == Kit.idA)
    }
}

@Suite struct DesktopBackupRetentionTests {
    typealias Kit = DesktopHarness

    @Test func desktopBackupsGoToTheirOwnFolderAndTheNewestTenAreKept() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let root = harness.home.root
        let configBackup = root.backupsDir.appendingPathComponent("20261101-000000-000")
        try Kit.write(["marker": "config-edit backup"], in: configBackup)
        let before = Kit.files(in: root.backupsDir)

        for round in 0..<12 {
            harness.clock.advance(by: 1)
            let target = round.isMultiple(of: 2) ? Kit.idB : Kit.idA
            try await harness.provider.switchTo(accountId: target, confirmed: false, origin: .switchboard)
        }

        let names = try FileManager.default.contentsOfDirectory(atPath: root.desktopBackupsDir.path)
            .filter { !$0.hasPrefix(".") }
        #expect(names.count == 10)
        #expect(Kit.files(in: root.backupsDir) == before)
        let mode = try FileManager.default.attributesOfItem(atPath: root.desktopBackupsDir
            .appendingPathComponent(names.sorted().last ?? "").path)[.posixPermissions] as? Int
        #expect(mode == 0o700)
    }
}
