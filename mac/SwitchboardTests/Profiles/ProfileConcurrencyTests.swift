import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct ProfileConcurrencyTests {
    @Test func twoAdoptionsOfOneIdAtOnceLetOnlyOneSucceed() async throws {
        for _ in 0..<20 {
            let fixture = try ProfileFixture()
            try fixture.signedInProfile("acct-1")
            let manager = fixture.manager

            @Sendable func attempt(_ label: String) async -> Account? {
                try? await manager.adopt(accountId: "acct-1", label: label, shareHistory: false)
            }
            async let first = attempt("A")
            async let second = attempt("B")
            let winners = await [first, second].compactMap { $0 }

            #expect(winners.count == 1)
            #expect(try await fixture.vault.account(id: "acct-1")?.label == winners.first?.label)
        }
    }
}

@Suite struct ProfileShareEdgeTests {
    @Test func anEmptyFolderThatCannotBeRemovedIsFailedAndKept() throws {
        let home = try TempHome()
        try home.write("x", to: ".claude/commands/keep.md")
        let sharing = ProfileSharing(root: home.root)
        let profile = try sharing.createHome(accountId: "a")
        let commands = profile.appendingPathComponent("commands", isDirectory: true)
        try FileManager.default.createDirectory(at: commands, withIntermediateDirectories: false)
        chmod(profile.path, 0o500)
        defer { chmod(profile.path, 0o700) }

        let outcomes = try sharing.share(accountId: "a", shareHistory: false)

        #expect(outcomes.first { $0.name == "commands" }?.outcome == .failed)
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: commands.path, isDirectory: &isDirectory)
        #expect(exists && isDirectory.boolValue)
    }

    @Test func aRefusedCaseVariantLeavesTheOtherFolderUntouched() throws {
        let home = try TempHome()
        let sharing = ProfileSharing(root: home.root)
        let created = try sharing.createHome(accountId: "acct-1")
        let accountFolder = created.deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: home.root.profilesDir.appendingPathComponent("ACCT-1").path)
        else { return }
        chmod(accountFolder.path, 0o750)

        #expect(throws: ProfileError.accountExists) { _ = try sharing.createHome(accountId: "ACCT-1") }
        #expect(try posixMode(accountFolder) == 0o750)
    }
}
