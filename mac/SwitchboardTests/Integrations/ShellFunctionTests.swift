import Foundation
import Testing
@testable import SwitchboardShared

/// A temp home with the stub `claude`, the shell integration installed and an rc file for each tested shell.
private func installedHome() throws -> TempHome {
    let home = try TempHome()
    try home.installStubClaude()
    try home.write("# bash\n", to: ".bashrc")
    try ShellHookIntegration(root: home.root, clock: FakeClock()).install()
    return home
}

private func writePointer(_ text: String, in home: TempHome) throws {
    try home.write(text, to: ".switchboard/active-claude-config-dir")
}

@Suite struct ShellFunctionRoutingTests {
    @Test(arguments: TestShell.allCases)
    func claudeRunsWithThePointersProfileAndKeepsItsArguments(shell: TestShell) async throws {
        let home = try installedHome()
        let profile = try home.folder("profiles/acc-1/home")
        try Pointer(root: home.root).write(configDir: profile)

        let result = try await home.runShell(shell, "claude a 'b c'")

        #expect(result.exitCode == 0)
        #expect(result.stdoutText == "dir=\(profile.path)\narg=a\narg=b c\n")
    }

    @Test(arguments: TestShell.allCases)
    func anOpenShellFollowsASwitch(shell: TestShell) async throws {
        let home = try installedHome()
        let first = try home.folder("profiles/acc-1/home")
        let second = try home.folder("profiles/acc-2/home")
        try Pointer(root: home.root).write(configDir: first)

        let result = try await home.runShell(shell, """
        claude
        printf '%s' "$SECOND" > "$HOME/.switchboard/active-claude-config-dir"
        claude
        : > "$HOME/.switchboard/active-claude-config-dir"
        claude
        """, env: ["SECOND": second.path])

        #expect(result.stdoutText == "dir=\(first.path)\ndir=\(second.path)\ndir=<unset>\n")
        #expect(result.exitCode == 0)
    }

    @Test(arguments: TestShell.allCases)
    func aMissingOrBlankPointerMeansSystemDefault(shell: TestShell) async throws {
        let home = try installedHome()

        let missing = try await home.runShell(shell, "claude")
        try writePointer(" \n", in: home)
        let blank = try await home.runShell(shell, "claude")

        #expect(missing.stdoutText == "dir=<unset>\n")
        #expect(blank.stdoutText == "dir=<unset>\n")
    }

    @Test(arguments: TestShell.allCases)
    func theExitStatusIsClaudes(shell: TestShell) async throws {
        let home = try installedHome()
        try home.write("#!/bin/sh\nexit 7\n", to: "stub-bin/claude")

        let result = try await home.runShell(shell, "claude; echo \"status=$?\"")

        #expect(result.stdoutText == "status=7\n")
    }

    @Test(.enabled(if: fishBinary != nil, "fish is not installed on this machine"))
    func fishRunsWithThePointersProfile() async throws {
        let home = try TempHome()
        try home.installStubClaude()
        _ = try home.folder(".config/fish")
        try ShellHookIntegration(root: home.root, clock: FakeClock()).install()
        let profile = try home.folder("profiles/acc 1/home")
        try Pointer(root: home.root).write(configDir: profile)

        let result = try await SystemProcessRunner().run(
            try #require(fishBinary), arguments: ["--no-config", "-c",
                                                 "source $HOME/.config/fish/conf.d/switchboard.fish; claude a 'b c'"],
            environment: home.environment())

        #expect(result.stdoutText == "dir=\(profile.path)\narg=a\narg=b c\n")
    }
}

@Suite struct ShellFunctionSafetyTests {
    @Test(arguments: TestShell.allCases)
    func aConfigDirTheUserSetWins(shell: TestShell) async throws {
        let home = try installedHome()
        try Pointer(root: home.root).write(configDir: try home.folder("profiles/acc-1/home"))

        let result = try await home.runShell(shell, "claude", env: ["CLAUDE_CONFIG_DIR": "/Users/me/my-claude"])

        #expect(result.stdoutText == "dir=/Users/me/my-claude\n")
    }

    @Test(arguments: TestShell.allCases)
    func thePointersContentIsDataAndNeverEvaluated(shell: TestShell) async throws {
        let names = ["$(touch pwned1)", "`touch pwned2`", "a;touch pwned3", "q\"uo'te $HOME *", "-n", "x\\ny"]
        for name in names {
            let home = try installedHome()
            let profile = try home.folder("profiles/" + name)
            try Pointer(root: home.root).write(configDir: profile)

            let result = try await home.runShell(shell, "claude")

            #expect(result.stdoutText == "dir=\(profile.path)\n", "\(name)")
            for marker in ["pwned1", "pwned2", "pwned3"] {
                #expect(!home.exists(marker), "\(name) ran a command")
            }
        }
    }

    @Test(arguments: TestShell.allCases)
    func anInvalidPointerRefusesWithoutStartingClaude(shell: TestShell) async throws {
        let home = try installedHome()
        let real = try home.folder("profiles/acc-1/home")
        let contents = ["profiles/acc-1/home", real.path + "\n" + real.path, real.path + "\r",
                        home.url.appendingPathComponent("profiles/gone").path]
        for content in contents {
            try writePointer(content, in: home)

            let result = try await home.runShell(shell, "claude; echo \"status=$?\"")

            #expect(result.stdoutText == "status=1\n", "\(content.debugDescription)")
            #expect(String(bytes: result.stderr, encoding: .utf8)?.contains("command claude") == true)
        }
    }

    @Test(arguments: TestShell.allCases)
    func anUnreadablePointerRefuses(shell: TestShell) async throws {
        let home = try installedHome()
        try Pointer(root: home.root).write(configDir: try home.folder("profiles/acc-1/home"))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: home.root.pointerFile.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                                       ofItemAtPath: home.root.pointerFile.path) }

        let result = try await home.runShell(shell, "claude; echo \"status=$?\"")

        #expect(result.stdoutText == "status=1\n")
    }
}
