import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct DesktopShapeTests {
    typealias Kit = DesktopHarness

    /// Asserts a refused operation wrote nothing.
    func expectUntouched(_ harness: Kit) async throws {
        #expect(harness.liveLogin.filter { !$0.key.hasPrefix("Session Storage") } == Kit.loginA)
        #expect(try await harness.desktopActive() == Kit.idA)
        #expect(!FileManager.default.fileExists(atPath: harness.home.root.desktopBackupsDir.path))
        #expect(harness.app.recordedCalls.isEmpty)
    }

    func expectNeedsUpdate(_ harness: Kit) async throws {
        do {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
            Issue.record("expected needsUpdate")
        } catch DesktopError.needsUpdate {
        }
        do {
            try await harness.provider.saveCurrentLogin(as: Kit.idB, confirmed: false)
            Issue.record("expected needsUpdate when saving")
        } catch DesktopError.needsUpdate {
        }
    }

    @Test func aMissingDataFolderIsRefused() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        try FileManager.default.removeItem(at: harness.dataDir)
        try await expectNeedsUpdate(harness)
        #expect(!FileManager.default.fileExists(atPath: harness.dataDir.path))
    }

    @Test func aLoginItemOfTheWrongKindIsRefused() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        try Kit.write(["Session Storage": "a file where a folder belongs"], in: harness.dataDir)
        try await expectNeedsUpdate(harness)
        try await expectUntouched(harness)
    }

    @Test func aSymlinkInPlaceOfALoginItemIsRefused() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let elsewhere = harness.home.url.appendingPathComponent("elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: harness.dataDir.appendingPathComponent("Session Storage"),
                                                   withDestinationURL: elsewhere)
        try await expectNeedsUpdate(harness)
        try await expectUntouched(harness)
    }

    @Test func aSymlinkInsideALoginFolderIsRefused() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        try FileManager.default.createSymbolicLink(
            at: harness.dataDir.appendingPathComponent("Local Storage/leveldb/LOCK"),
            withDestinationURL: harness.home.url.appendingPathComponent("outside"))
        try await expectNeedsUpdate(harness)
        try await expectUntouched(harness)
    }

    @Test func aSymlinkedDataFolderIsRefused() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let real = harness.home.url.appendingPathComponent("real-claude")
        try FileManager.default.moveItem(at: harness.dataDir, to: real)
        try FileManager.default.createSymbolicLink(at: harness.dataDir, withDestinationURL: real)
        try await expectNeedsUpdate(harness)
        #expect(Kit.loginOnly(Kit.files(in: real)) == Kit.loginA)
    }

    @Test func aConfigThatIsNotAJSONObjectIsRefused() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let config = harness.dataDir.appendingPathComponent("config.json")
        try Data("[1, 2]".utf8).write(to: config)
        try await expectNeedsUpdate(harness)
        #expect(try String(contentsOf: config, encoding: .utf8) == "[1, 2]")
        #expect(try await harness.desktopActive() == Kit.idA)
    }

    @Test func aFaultyTargetSnapshotIsRefusedAndMarkedNeedsUpdate() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        try Data("not json".utf8).write(to: harness.snapshotDir(Kit.idB).appendingPathComponent("config.json"))
        do {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
            Issue.record("expected needsUpdate")
        } catch DesktopError.needsUpdate {
        }
        try await expectUntouched(harness)
        #expect(try await harness.vault.desktopLogin(accountId: Kit.idB)?.status == .needsUpdate)
    }

    @Test func anAccountIdThatIsNotAPlainNameIsRefusedBeforeAnyPathIsBuilt() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        for id in ["../escape", "a/b", "..", "."] {
            await #expect(throws: DesktopError.invalidAccount) {
                try await harness.provider.saveCurrentLogin(as: id, confirmed: false)
            }
            await #expect(throws: DesktopError.invalidAccount) {
                try await harness.provider.switchTo(accountId: id, confirmed: false, origin: .switchboard)
            }
        }
        #expect(!FileManager.default.fileExists(atPath: harness.home.url.appendingPathComponent("escape").path))
        try await expectUntouched(harness)
    }
}

@Suite struct DesktopUnsavedLoginTests {
    typealias Kit = DesktopHarness

    @Test func aLoginNoAccountOwnsIsNeverSwappedAway() async throws {
        let harness = try Kit()
        try Kit.write(Kit.loginA, in: harness.dataDir)
        try await harness.addSnapshot(Kit.idB, files: Kit.loginB)

        await #expect(throws: DesktopError.currentLoginNotSaved) {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        }
        await #expect(throws: DesktopError.currentLoginNotSaved) {
            try await harness.provider.signInAnother(confirmed: false)
        }
        #expect(harness.liveLogin == Kit.loginA)
        #expect(!FileManager.default.fileExists(atPath: harness.home.root.desktopBackupsDir.path))
        #expect(harness.app.recordedCalls.isEmpty)
    }

    @Test func aSignedOutDesktopCanBeSwitchedWithoutAnActiveAccount() async throws {
        let harness = try Kit()
        try Kit.write(Kit.otherFiles, in: harness.dataDir)
        try await harness.addSnapshot(Kit.idB, files: Kit.loginB)
        try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        #expect(harness.liveLogin == Kit.loginB)
        #expect(try await harness.desktopActive() == Kit.idB)
    }
}
