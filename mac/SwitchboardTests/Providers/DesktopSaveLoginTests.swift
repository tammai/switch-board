import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct DesktopSaveLoginTests {
    typealias Kit = DesktopHarness

    @Test func savingTheCurrentLoginCopiesItIntoAPrivateSnapshotAndMakesItActive() async throws {
        let harness = try Kit()
        try Kit.write(Kit.loginA.merging(Kit.otherFiles) { first, _ in first }, in: harness.dataDir)
        try await harness.addAccount("acc-x")

        try await harness.provider.saveCurrentLogin(as: "acc-x", confirmed: false)

        let folder = harness.snapshotDir("acc-x")
        #expect(Kit.files(in: folder) == Kit.loginA)
        let mode = try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int
        #expect(mode == 0o700)
        let login = try #require(try await harness.vault.desktopLogin(accountId: "acc-x"))
        #expect(login.status == .ready)
        #expect(login.snapshotPath == folder.path)
        #expect(try await harness.desktopActive() == "acc-x")
        #expect(harness.liveLogin == Kit.loginA)
        #expect(harness.otherFilesUntouched)
        #expect(harness.app.recordedCalls.isEmpty)
    }

    @Test func savingReplacesAnOlderSnapshotWhole() async throws {
        let harness = try Kit()
        try Kit.write(Kit.loginA, in: harness.dataDir)
        try await harness.addSnapshot("acc-x", files: ["Session Storage/old.log": "old", "Cookies": "old"])

        try await harness.provider.saveCurrentLogin(as: "acc-x", confirmed: false)
        #expect(Kit.files(in: harness.snapshotDir("acc-x")) == Kit.loginA)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: harness.home.root.desktopSnapshotsDir.path)
        #expect(leftovers == ["acc-x"])
    }

    @Test func savingWhileClaudeRunsNeedsConfirmationThenQuitsAndReopensIt() async throws {
        let harness = try Kit()
        try Kit.write(Kit.loginA, in: harness.dataDir)
        try await harness.addAccount("acc-x")
        harness.app.running.mutate { $0 = true }

        await #expect(throws: DesktopError.needsConfirmation) {
            try await harness.provider.saveCurrentLogin(as: "acc-x", confirmed: false)
        }
        #expect(!FileManager.default.fileExists(atPath: harness.snapshotDir("acc-x").path))

        try await harness.provider.saveCurrentLogin(as: "acc-x", confirmed: true)
        #expect(harness.app.recordedCalls == [.quit, .open])
        #expect(Kit.files(in: harness.snapshotDir("acc-x")) == Kit.loginA)
    }

    @Test func savingWithNoLoginIsRefused() async throws {
        let harness = try Kit()
        try Kit.write(Kit.otherFiles, in: harness.dataDir)
        try await harness.addAccount("acc-x")
        await #expect(throws: DesktopError.noLogin) {
            try await harness.provider.saveCurrentLogin(as: "acc-x", confirmed: false)
        }
        await #expect(throws: DesktopError.unknownAccount) {
            try await harness.provider.saveCurrentLogin(as: "nobody", confirmed: false)
        }
        #expect(try await harness.vault.desktopLogin(accountId: "acc-x") == nil)
    }
}

@Suite struct DesktopSignInAnotherTests {
    typealias Kit = DesktopHarness

    @Test func signingInAnotherSavesTheCurrentLoginAndOpensClaudeSignedOut() async throws {
        let harness = try Kit()
        try await harness.standardSetup()

        try await harness.provider.signInAnother(confirmed: false)

        #expect(Kit.files(in: harness.snapshotDir(Kit.idA)) == Kit.loginA)
        #expect(harness.liveLogin.isEmpty)
        #expect(harness.otherFilesUntouched)
        #expect(try await harness.desktopActive() == nil)
        #expect(harness.app.recordedCalls == [.open])
        let backups = try FileManager.default.contentsOfDirectory(atPath: harness.home.root.desktopBackupsDir.path)
        #expect(backups.count == 1)
        #expect(!FileManager.default.fileExists(atPath: harness.home.root.desktopJournalFile.path))
    }

    @Test func afterSigningInTheNewLoginIsSavedAndBothCanBeSwitched() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        try await harness.provider.signInAnother(confirmed: false)
        try Kit.write(["Cookies": "cookie-c", "config.json": #"{"account":"c"}"#], in: harness.dataDir)
        try await harness.addAccount("acc-c")

        try await harness.provider.saveCurrentLogin(as: "acc-c", confirmed: false)
        try await harness.provider.switchTo(accountId: Kit.idA, confirmed: false, origin: .switchboard)
        #expect(harness.liveLogin == Kit.loginA)
        try await harness.provider.switchTo(accountId: "acc-c", confirmed: false, origin: .switchboard)
        #expect(harness.liveLogin == ["Cookies": "cookie-c", "config.json": #"{"account":"c"}"#])
    }

    @Test func signingInAnotherWhileClaudeRunsNeedsConfirmation() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        harness.app.running.mutate { $0 = true }
        await #expect(throws: DesktopError.needsConfirmation) {
            try await harness.provider.signInAnother(confirmed: false)
        }
        #expect(harness.liveLogin == Kit.loginA)
        try await harness.provider.signInAnother(confirmed: true)
        #expect(harness.app.recordedCalls == [.quit, .open])
        #expect(harness.liveLogin.isEmpty)
    }
}
