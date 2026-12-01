import Foundation
import Testing
@testable import SwitchboardShared

/// A fake `claude` at the first candidate path (`~/.local/bin/claude` in the temp home) running `script`.
@MainActor
func installClaude(_ harness: AppHarness, script: String) throws {
    let url = harness.home.root.home.appendingPathComponent(".local/bin/claude")
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("#!/bin/sh\n\(script)\n".utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
}

@MainActor
func doctorRow(_ harness: AppHarness, _ id: String) throws -> DoctorCheck {
    try #require(harness.model.doctorChecks.first { $0.id == id }, "no row \(id)")
}

// Contract DR1–DR3.
@MainActor
@Suite struct AppDoctorTests {
    /// Launched, with Work and Personal added (profile folders only, signed out).
    private func launched(orca: FakeOrcaMode = .absent) async throws -> AppHarness {
        let harness = try AppHarness(orca: orca)
        await harness.model.launch(startLoops: false)
        try await harness.addAccount("acc-a", label: "Work")
        harness.clock.advance(by: 1)
        try await harness.addAccount("acc-b", label: "Personal")
        await harness.model.reload()
        return harness
    }

    /// Writes the identity and Keychain item Claude Code leaves after a login, matching `addAccount`'s account.
    private func signIn(_ harness: AppHarness, _ id: String) throws {
        let dir = harness.home.root.profilesDir.appendingPathComponent("\(id)/home")
        let identity = ["oauthAccount": ["accountUuid": "uuid-\(id)", "emailAddress": "\(id)@example.com"]]
        try JSONSerialization.data(withJSONObject: identity).write(to: dir.appendingPathComponent(".claude.json"))
        harness.keychain.seed(service: ClaudeKeychainNaming.service(forConfigDir: dir.path), account: "someone",
                              data: Data("{}".utf8))
    }

    @Test func runDoctorListsEveryCheckInOrderAndWhenItRan() async throws {
        let harness = try await launched()

        await harness.model.runDoctor()

        let ids = harness.model.doctorChecks.map(\.id)
        #expect(ids == ["orca", "claude-code", "claude-desktop", "pointer", "profile-acc-a", "profile-acc-b",
                        "integration-shell", "integration-vscode", "integration-statusline", "integration-hooks"])
        #expect(harness.model.doctorRanAt?.hasPrefix("Last run ") == true)
        #expect(try doctorRow(harness, "profile-acc-a").title == "Claude Code: Work")
    }

    @Test func orcaNotInstalledIsOkAndRunningShowsItsVersion() async throws {
        let absent = try await launched()
        await absent.model.runDoctor()
        #expect(try doctorRow(absent, "orca").state == .passed)
        #expect(try doctorRow(absent, "orca").detail == "Not installed")

        let running = try await launched(orca: .running)
        await running.model.runDoctor()
        let row = try doctorRow(running, "orca")
        #expect(row.state == .passed)
        #expect(row.detail.hasPrefix("Orca ") && row.detail.hasSuffix(" is running"))
    }

    @Test func claudeCodeShowsItsVersionRedactedOrSaysWhereItLooked() async throws {
        let missing = try await launched()
        await missing.model.runDoctor()
        let none = try doctorRow(missing, "claude-code")
        #expect(none.state == .warning)
        #expect(none.detail.contains("~/.claude/local") && none.detail.contains("/usr/local/bin"))

        let found = try await launched()
        let token = "sk-ant-oat01-" + String(repeating: "A", count: 36)
        try installClaude(found, script: "echo '2.1.80 (Claude Code) \(token)'")
        await found.model.runDoctor()
        let row = try doctorRow(found, "claude-code")
        #expect(row.state == .passed)
        #expect(row.detail.hasPrefix("2.1.80 (Claude Code)"))
        #expect(!row.detail.contains("sk-ant-oat01-AAAA"))
    }

    @Test func aPointerAtAnotherProfileIsAProblemThatTheFixRepairs() async throws {
        let harness = try await launched()
        await harness.model.switchCode(to: "acc-a")
        await harness.model.outcomesHandled(atLeast: 1)
        await harness.model.runDoctor()
        #expect(try doctorRow(harness, "pointer").state == .passed)
        let personal = harness.home.root.profilesDir.appendingPathComponent("acc-b/home")
        try Data(personal.path.utf8).write(to: harness.home.root.pointerFile)

        await harness.model.runDoctor()
        let broken = try doctorRow(harness, "pointer")
        #expect(broken.state == .problem)
        #expect(broken.fix == .repairPointer)

        await harness.model.applyDoctorFix(.repairPointer)

        let work = harness.home.root.profilesDir.appendingPathComponent("acc-a/home")
        guard case .profile(let target) = Pointer(root: harness.home.root).read() else {
            Issue.record("the pointer isn't a profile")
            return
        }
        #expect(target.standardizedFileURL.path == work.standardizedFileURL.path)
        #expect(try doctorRow(harness, "pointer").state == .passed)
    }

    @Test func profilesReadSignedInSignedOutOrMissing() async throws {
        let harness = try await launched()
        try signIn(harness, "acc-a")
        try FileManager.default.removeItem(at: harness.home.root.profilesDir.appendingPathComponent("acc-b"))
        try await harness.addAccount("acc-c", label: "Spare")
        await harness.model.reload()

        await harness.model.runDoctor()

        #expect(try doctorRow(harness, "profile-acc-a").state == .passed)
        #expect(try doctorRow(harness, "profile-acc-a").detail == "Signed in")
        #expect(try doctorRow(harness, "profile-acc-b").state == .problem)
        #expect(try doctorRow(harness, "profile-acc-c").state == .warning)
        #expect(try doctorRow(harness, "profile-acc-c").detail == "Sign in again")
    }

    @Test func integrationsReadOffOrNeedAttentionWithTheSettingsHint() async throws {
        let harness = try await launched()
        await harness.model.setIntegration(.shell, on: true)
        try FileManager.default.removeItem(at: harness.home.root.home.appendingPathComponent(".zshrc"))

        await harness.model.runDoctor()

        #expect(try doctorRow(harness, "integration-vscode").detail == "Off")
        let shell = try doctorRow(harness, "integration-shell")
        #expect(shell.state == .warning)
        #expect(shell.detail.contains("~/.zshrc"))
        #expect(shell.detail.hasSuffix("Turn it off and on under Integrations above."))
    }

    @Test func runningTheDoctorWritesNothing() async throws {
        let harness = try await launched()
        try signIn(harness, "acc-a")
        try installClaude(harness, script: "echo 2.1.80")
        await harness.model.switchCode(to: "acc-a")
        await harness.model.outcomesHandled(atLeast: 1)
        let before = try everyFile(harness.home.url)
        let stored = try await harness.vault.codeProfile(accountId: "acc-a")?.status

        await harness.model.runDoctor()

        #expect(try everyFile(harness.home.url) == before)
        #expect(try await harness.vault.codeProfile(accountId: "acc-a")?.status == stored)
    }

    @Test func aKeychainErrorIsAWarningRowAndTheOtherChecksStillRun() async throws {
        let harness = try await launched()
        // A signed-out profile never reaches the Keychain; a signed-in one does.
        try signIn(harness, "acc-a")
        harness.keychain.fail(with: -25_308)

        await harness.model.runDoctor()

        let row = try doctorRow(harness, "profile-acc-a")
        #expect(row.state == .warning)
        #expect(row.detail.hasPrefix("Couldn't check: "))
        #expect(harness.model.doctorChecks.count == 10)
    }

    /// Every regular file under `folder` with its bytes, the SQLite store's files left out (reads may touch them).
    private func everyFile(_ folder: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = walker?.nextObject() as? URL {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
                  !url.lastPathComponent.hasPrefix("switchboard.db") else { continue }
            result[url.path] = try Data(contentsOf: url)
        }
        return result
    }
}
