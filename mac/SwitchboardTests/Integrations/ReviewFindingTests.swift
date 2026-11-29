import Foundation
import Testing
@testable import SwitchboardShared

private let claudePath = ".claude/settings.json"
private let vscodePath = "Library/Application Support/Code/User/settings.json"
private let hookPath = ".switchboard/bin/switchboard-session-hook"

/// Every file under `folder`, hidden ones included.
private func allFiles(under folder: URL) -> [URL] {
    let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
    return (walker?.allObjects as? [URL]) ?? []
}

@Suite struct HookPayloadNeverOnDiskTests {
    // H1 / SEC-001: a hook killed while Claude is still writing its payload leaves no copy of the prompt.
    @Test func aHookKilledMidPayloadLeavesNoPromptOnDisk() async throws {
        let home = try TempHome()
        try SessionHooksIntegration(root: home.root, clock: FakeClock()).install()
        let hook = shQuoted(home.url.appendingPathComponent(hookPath).path)
        let payload = "{\"session_id\": \"s-1\", \"hook_event_name\": \"UserPromptSubmit\","
            + " \"prompt\": \"TOPSECRETPROMPT"

        let result = try await SystemProcessRunner().run(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", """
        ( printf '%s' "$SB_INPUT"; sleep 3 ) | \(hook) &
        sleep 1
        kill -9 $! 2>/dev/null
        wait 2>/dev/null
        exit 0
        """], environment: home.environment(["SB_INPUT": payload]))

        #expect(result.exitCode == 0)
        for file in allFiles(under: home.url.appendingPathComponent(".switchboard")) {
            let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            #expect(!text.contains("TOPSECRETPROMPT"), "\(file.lastPathComponent)")
        }
    }

    // M2: values are checked as plutil reads them, not after the shell strips trailing newlines.
    @Test(arguments: ["{\"session_id\": \"abc\\n\", \"hook_event_name\": \"Stop\"}",
                      "{\"session_id\": \"abc\", \"hook_event_name\": \"Stop\\n\"}"])
    func aTrailingNewlineInTheIdOrEventWritesNothing(input: String) async throws {
        let home = try TempHome()
        try SessionHooksIntegration(root: home.root, clock: FakeClock()).install()

        let result = try await home.runPiped(shQuoted(home.url.appendingPathComponent(hookPath).path), input: input)

        #expect(result.exitCode == 0)
        let sessions = home.url.appendingPathComponent(".switchboard/sessions")
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: sessions.path)) ?? []).isEmpty)
    }

    @Test func theStatusLinePayloadFixtureFeedsTheWrapper() async throws {
        let home = try TempHome()
        try StatusLineFeedIntegration(root: home.root, clock: FakeClock()).install()
        let fixture = try String(contentsOf: integrationFixtures.appendingPathComponent("statusline-payload.json"),
                                 encoding: .utf8)
        let wrapper = shQuoted(home.url.appendingPathComponent(".switchboard/bin/switchboard-statusline").path)

        let result = try await home.runPiped(wrapper, input: fixture)

        #expect(result.exitCode == 0)
        let feed = try jsonObject(StatusLineFeed.feedFile(configDirPath: nil, root: home.root))
        #expect(feed["rate_limits"] as? NSDictionary == (try jsonObject(fixture))["rate_limits"] as? NSDictionary)
    }
}

@Suite struct OwnedPathSymlinkTests {
    // H2 / SEC-003: a symlink where Switchboard's script goes is the user's: never written through.
    @Test func aSymlinkAtAScriptPathIsRefusedAndItsTargetUntouched() throws {
        let home = try TempHome()
        let target = try home.write("mine\n", to: "elsewhere/target.txt")
        _ = try home.folder(".switchboard/bin")
        let link = home.url.appendingPathComponent(".switchboard/bin/switchboard-statusline")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let integration = StatusLineFeedIntegration(root: home.root, clock: FakeClock())

        #expect(throws: IntegrationError.userOwned(path: link.path)) { try integration.install() }
        #expect(try home.text("elsewhere/target.txt") == "mine\n")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == target.path)
        #expect(!home.exists(claudePath))
        #expect(integration.status() == .notInstalled)
    }

    @Test func aSymlinkedScriptFolderIsRefused() throws {
        let home = try TempHome()
        let outside = try home.folder("elsewhere")
        _ = try home.folder(".switchboard")
        let link = home.url.appendingPathComponent(".switchboard/shell")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let shell = ShellHookIntegration(root: home.root, clock: FakeClock())

        #expect(throws: IntegrationError.userOwned(path: link.path)) { try shell.install() }
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
        #expect(!home.exists(".zshrc"))
    }

    @Test func theHookNeverWritesThroughASymlinkedSessionsFolder() async throws {
        let home = try TempHome()
        try SessionHooksIntegration(root: home.root, clock: FakeClock()).install()
        let outside = try home.folder("elsewhere")
        try FileManager.default.createSymbolicLink(at: home.url.appendingPathComponent(".switchboard/sessions"),
                                                   withDestinationURL: outside)
        let input = "{\"session_id\": \"s-1\", \"hook_event_name\": \"Stop\"}"

        let result = try await home.runPiped(shQuoted(home.url.appendingPathComponent(hookPath).path), input: input)

        #expect(result.exitCode == 0)
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
    }
}

@Suite struct EmptyContainerTests {
    // H3: an empty container the user had is theirs and stays.
    @Test func emptyHooksTheUserHadComeBackByteForByte() throws {
        let home = try TempHome()
        let original = "{\n  \"hooks\" : {\n\n  }\n}\n"
        try home.write(original, to: claudePath)
        let hooks = SessionHooksIntegration(root: home.root, clock: FakeClock())

        try hooks.install()
        try hooks.uninstall()

        #expect(try home.text(claudePath) == original)
    }

    @Test func anEmptyEventTheUserHadStaysWhenTheyChangedSomethingElse() throws {
        let home = try TempHome()
        let file = try home.write("{\"hooks\": {\"Stop\": []}, \"model\": \"opus\"}", to: claudePath)
        let hooks = SessionHooksIntegration(root: home.root, clock: FakeClock())
        try hooks.install()
        var settings = try jsonObject(file)
        settings["model"] = "sonnet"
        try JSONSerialization.data(withJSONObject: settings).write(to: file)

        try hooks.uninstall()

        let result = try jsonObject(file)
        #expect(result["hooks"] as? NSDictionary == ["Stop": []] as NSDictionary)
    }

    @Test func anEmptyVSCodeEnvironmentTheUserHadStays() throws {
        let home = try TempHome()
        let original = "{\"claudeCode.environmentVariables\": [], \"editor.fontSize\": 13}"
        let file = try home.write(original, to: vscodePath)
        try Pointer(root: home.root).write(configDir: try home.folder("profiles/acc-1/home"))
        let vscode = VSCodeEnvIntegration(root: home.root, clock: FakeClock())

        try vscode.install()
        try vscode.apply(.systemDefault)
        #expect(try jsonObject(file)["claudeCode.environmentVariables"] as? NSArray == [])
        try vscode.uninstall()

        #expect(try home.text(vscodePath) == original)
    }
}

@Suite struct ShapeAndRecoveryTests {
    // H4: only {"type": "command", …} is chained.
    @Test func aStatusLineWithoutATypeIsRefused() throws {
        let home = try TempHome()
        let original = "{\"statusLine\": {\"command\": \"echo hi\"}}"
        let file = try home.write(original, to: claudePath)
        let integration = StatusLineFeedIntegration(root: home.root, clock: FakeClock())

        #expect(throws: IntegrationError.userOwned(path: file.path)) { try integration.install() }
        #expect(try home.text(claudePath) == original)
    }

    // M4: uninstall checks every file before it changes any.
    @Test func aRefusedShellUninstallChangesNoFile() throws {
        let home = try TempHome()
        try home.write("# zsh\n", to: ".zshrc")
        try home.write("# bash\n", to: ".bashrc")
        let shell = ShellHookIntegration(root: home.root, clock: FakeClock())
        try shell.install()
        let zshrc = try home.text(".zshrc")
        let bashrc = try home.text(".bashrc").replacingOccurrences(of: "# <<< switchboard <<<",
                                                                   with: "export MINE=1\n# <<< switchboard <<<")
        try home.write(bashrc, to: ".bashrc")

        #expect(throws: IntegrationError.editedByHand(path: home.url.appendingPathComponent(".bashrc").path)) {
            try shell.uninstall()
        }
        #expect(try home.text(".zshrc") == zshrc)
        #expect(try home.text(".bashrc") == bashrc)
    }

    // L8: a kill after the record names a new value and after the file has it is not a hand edit.
    @Test func aVSCodeSwitchKilledBeforeItsRecordCaughtUpIsStillInstalled() throws {
        let home = try TempHome()
        let first = try home.folder("profiles/acc-1/home")
        let second = try home.folder("profiles/acc-2/home")
        try Pointer(root: home.root).write(configDir: first)
        let vscode = VSCodeEnvIntegration(root: home.root, clock: FakeClock())
        try vscode.install()
        try vscode.apply(.profile(second))
        let record = home.root.appSupportDir.appendingPathComponent("integrations/vscode.json")
        var fields = try jsonObject(record)
        fields["written"] = first.path
        fields["pending"] = second.path
        try JSONSerialization.data(withJSONObject: fields).write(to: record)

        #expect(vscode.status() == .installed)
        try vscode.uninstall()
        #expect(!home.exists(vscodePath))
    }
}

@Suite struct ShellCommandShadowingTests {
    // M3 / SEC-006: a user's own `cat` can't change how the pointer is read.
    @Test(arguments: TestShell.allCases)
    func aCatFunctionOfTheUsersDoesNotChangeTheTarget(shell: TestShell) async throws {
        let home = try TempHome()
        try home.installStubClaude()
        try home.write("# bash\n", to: ".bashrc")
        try ShellHookIntegration(root: home.root, clock: FakeClock()).install()
        let profile = try home.folder("profiles/acc-1/home")
        try Pointer(root: home.root).write(configDir: profile)

        let result = try await home.runShell(shell, "function cat { printf '/tmp'; }\nclaude")

        #expect(result.stdoutText == "dir=\(profile.path)\n")
    }
}
