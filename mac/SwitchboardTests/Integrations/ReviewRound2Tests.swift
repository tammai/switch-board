import Foundation
import Testing
@testable import SwitchboardShared

private let hookPath = ".switchboard/bin/switchboard-session-hook"

/// Runs `claude` in fish after sourcing the installed conf.d file.
private func runFish(_ home: TempHome, _ script: String = "claude") async throws -> ProcessResult {
    try await SystemProcessRunner().run(
        try #require(fishBinary),
        arguments: ["--no-config", "-c", "source $HOME/.config/fish/conf.d/switchboard.fish; " + script],
        environment: home.environment())
}

private func fishHome() throws -> TempHome {
    let home = try TempHome()
    try home.installStubClaude()
    _ = try home.folder(".config/fish")
    try ShellHookIntegration(root: home.root, clock: FakeClock()).install()
    return home
}

// R2-H1 / R2-1: fish reads the pointer exactly and refuses what zsh and bash refuse. Runs only where fish exists.
@Suite(.enabled(if: fishBinary != nil, "fish is not installed on this machine"))
struct FishFunctionTests {
    @Test func aPointerWithATrailingNewlineOrNoneSelectsTheProfile() async throws {
        let home = try fishHome()
        let profile = try home.folder("profiles/a b;$(x)/home")
        for suffix in ["", "\n"] {
            try home.write(profile.path + suffix, to: ".switchboard/active-claude-config-dir")
            #expect(try await runFish(home).stdoutText == "dir=\(profile.path)\n", "\(suffix.debugDescription)")
        }
    }

    @Test func anEmptyOrMissingPointerIsSystemDefault() async throws {
        let home = try fishHome()
        #expect(try await runFish(home).stdoutText == "dir=<unset>\n")
        try home.write(" \n", to: ".switchboard/active-claude-config-dir")
        #expect(try await runFish(home).stdoutText == "dir=<unset>\n")
    }

    @Test func badPointersRefuseWithoutStartingClaude() async throws {
        let home = try fishHome()
        let real = try home.folder("profiles/acc-1/home")
        for content in ["relative/path", real.path + "\n" + real.path, real.path + "\r", "/no/such/folder"] {
            try home.write(content, to: ".switchboard/active-claude-config-dir")
            let result = try await runFish(home, "claude; echo status=$status")
            #expect(result.stdoutText == "status=1\n", "\(content.debugDescription)")
        }
    }

    @Test func anUnreadableOrFolderPointerRefuses() async throws {
        let home = try fishHome()
        let pointer = home.root.pointerFile
        try FileManager.default.createDirectory(at: pointer, withIntermediateDirectories: true)
        #expect(try await runFish(home, "claude; echo status=$status").stdoutText == "status=1\n")
        try FileManager.default.removeItem(at: pointer)
        try Pointer(root: home.root).write(configDir: try home.folder("profiles/acc-1/home"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: pointer.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: pointer.path) }
        #expect(try await runFish(home, "claude; echo status=$status").stdoutText == "status=1\n")
    }
}

@Suite struct ShellInstallRecoveryTests {
    // R2-M1: when undoing a failed install fails too, the record stays so uninstall can finish it.
    @Test func aFailedInstallWhoseUndoFailsIsFinishedByUninstall() throws {
        let home = try TempHome()
        try home.write("# zsh\n", to: ".zshrc")
        try home.write("# bash\n", to: ".bashrc")
        var shell = ShellHookIntegration(root: home.root, clock: FakeClock())
        let zshrcWrites = LockedBox(0)
        shell.store.safeFS.afterWrite = { url in
            if url.lastPathComponent == ".bashrc" { throw SafeFSError.verifyFailed }
            if url.lastPathComponent == ".zshrc" {
                zshrcWrites.mutate { $0 += 1 }
                if zshrcWrites.value > 1 { throw SafeFSError.verifyFailed }
            }
        }

        #expect(throws: (any Error).self) { try shell.install() }
        #expect(shell.status() == .needsAttention("The install was interrupted"))

        shell.store.safeFS.afterWrite = nil
        try shell.uninstall()
        #expect(try home.text(".zshrc") == "# zsh\n")
        #expect(try home.text(".bashrc") == "# bash\n")
        #expect(shell.status() == .notInstalled)
    }

    // R2-L2: a refused install leaves none of its scripts behind.
    @Test func aSymlinkAtOneScriptLeavesNoOtherScriptBehind() throws {
        let home = try TempHome()
        let target = try home.write("mine\n", to: "elsewhere/claude.fish")
        _ = try home.folder(".switchboard/shell")
        let link = home.url.appendingPathComponent(".switchboard/shell/claude.fish")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        #expect(throws: IntegrationError.userOwned(path: link.path)) {
            try ShellHookIntegration(root: home.root, clock: FakeClock()).install()
        }
        #expect(!home.exists(".switchboard/shell/claude.sh"))
    }

    // R2-L1 / R2-3: a script folder that became a symlink after install is the user's: uninstall deletes nothing there.
    @Test func uninstallNeverDeletesThroughAFolderThatBecameASymlink() throws {
        let home = try TempHome()
        let shell = ShellHookIntegration(root: home.root, clock: FakeClock())
        try shell.install()
        let folder = home.url.appendingPathComponent(".switchboard/shell")
        try FileManager.default.removeItem(at: folder)
        let users = try home.write("my own script\n", to: "elsewhere/claude.sh")
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: users.deletingLastPathComponent())

        try shell.uninstall()

        #expect(try home.text("elsewhere/claude.sh") == "my own script\n")
    }
}

@Suite struct HookValueTests {
    // R2-L3: a NUL in the id is never shortened into a valid one.
    @Test func aSessionIdWithANulWritesNothing() async throws {
        let home = try TempHome()
        try SessionHooksIntegration(root: home.root, clock: FakeClock()).install()
        let input = "{\"session_id\": \"abc\\u0000\", \"hook_event_name\": \"Stop\"}"

        let result = try await home.runPiped(shQuoted(home.url.appendingPathComponent(hookPath).path), input: input)

        #expect(result.exitCode == 0)
        #expect(!home.exists(".switchboard/sessions/abc.json"))
    }

    // R2-L5: non-ASCII paths survive the C locale the hook runs in.
    @Test func aNonASCIICwdIsRecordedExactly() async throws {
        let home = try TempHome()
        try SessionHooksIntegration(root: home.root, clock: FakeClock()).install()
        let cwd = "/Users/example/código/日本 ✓"
        let input = "{\"session_id\": \"s-1\", \"hook_event_name\": \"Stop\", \"cwd\": \"\(cwd)\"}"

        _ = try await home.runPiped(shQuoted(home.url.appendingPathComponent(hookPath).path), input: input)

        #expect(try jsonObject(home.url.appendingPathComponent(".switchboard/sessions/s-1.json"))["cwd"] as? String
                == cwd)
    }

    // R2-L6: a hook started with its stdin closed prints nothing.
    @Test func aClosedStdinPrintsNothing() async throws {
        let home = try TempHome()
        try SessionHooksIntegration(root: home.root, clock: FakeClock()).install()
        let hook = shQuoted(home.url.appendingPathComponent(hookPath).path)

        let result = try await SystemProcessRunner().run(URL(fileURLWithPath: "/bin/sh"),
                                                         arguments: ["-c", hook + " <&-"],
                                                         environment: home.environment())

        #expect(result.exitCode == 0)
        #expect(result.stderr.isEmpty)
        #expect(result.stdout.isEmpty)
    }

    // R3-L1: the statusLine wrapper started with its stdin closed doesn't hang and runs the user's command.
    @Test func theWrapperWithAClosedStdinStillRunsTheUsersCommand() async throws {
        let home = try TempHome()
        try StatusLineFeedIntegration(root: home.root, clock: FakeClock()).install()
        let wrapper = shQuoted(home.url.appendingPathComponent(".switchboard/bin/switchboard-statusline").path)

        let result = try await SystemProcessRunner().run(URL(fileURLWithPath: "/bin/sh"),
                                                         arguments: ["-c", wrapper + " 'echo mine' <&-"],
                                                         environment: home.environment())

        #expect(result.exitCode == 0)
        #expect(result.stdoutText == "mine\n")
        #expect(result.stderr.isEmpty)
    }
}
