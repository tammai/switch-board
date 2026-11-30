import Foundation
import Testing
@testable import SwitchboardShared

// Contract D3.2: a switch may keep an unsaved Desktop login in its backup when the caller says so.
@Suite struct DesktopSwitchAnywayTests {
    typealias Kit = DesktopHarness

    /// Signed in as A, then *Sign in another account*: Claude reopens signed out and writes files no account owns.
    private func afterSignInAnother() async throws -> Kit {
        let harness = try Kit()
        try await harness.standardSetup()
        try await harness.provider.signInAnother(confirmed: false)
        try Kit.write(["config.json": #"{"signedOut":true}"#, "Local Storage/leveldb/000001.log": "blank"],
                      in: harness.dataDir)
        return harness
    }

    private func backedUp(_ harness: Kit) throws -> [String] {
        let backups = harness.home.root.desktopBackupsDir
        return try FileManager.default.contentsOfDirectory(atPath: backups.path).filter { !$0.hasPrefix(".") }
            .flatMap { Kit.files(in: backups.appendingPathComponent($0)).values }
    }

    @Test func aSwitchWithAnUnsavedLoginIsStillRefusedByDefault() async throws {
        let harness = try await afterSignInAnother()
        let before = Kit.files(in: harness.dataDir)

        await #expect(throws: DesktopError.currentLoginNotSaved) {
            try await harness.provider.switchTo(accountId: Kit.idA, confirmed: false, origin: .switchboard)
        }
        #expect(Kit.files(in: harness.dataDir) == before)
    }

    @Test func switchingAnywayKeepsTheUnsavedLoginInTheBackupAndSwitches() async throws {
        let harness = try await afterSignInAnother()

        try await harness.provider.switchTo(accountId: Kit.idA, confirmed: false, origin: .switchboard,
                                            keepingUnsaved: true)

        #expect(harness.liveLogin == Kit.loginA)
        #expect(try await harness.desktopActive() == Kit.idA)
        #expect(try backedUp(harness).contains(#"{"signedOut":true}"#))
        #expect(harness.otherFilesUntouched)
    }
}
