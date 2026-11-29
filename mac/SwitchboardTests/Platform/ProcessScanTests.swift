import Foundation
import Testing
@testable import SwitchboardShared

private let psArguments = ["-axww", "-o", "pid=,ppid=,tty=,comm="]

private let psOutput = """
    1     0 ??       /sbin/launchd
  600     1 ??       /Applications/iTerm.app/Contents/MacOS/iTerm2
  601   600 ttys004  -zsh
  602   601 ttys004  /Users/example/.local/share/claude/versions/2.1.3
  603   600 ??       /Applications/Visual Studio Code.app/Contents/MacOS/Electron Helper
not a process line
  604
"""

@Suite struct ProcessScanTests {
    @Test func psOutputBecomesPidParentTtyAndExecutable() async throws {
        let runner = FakeProcessRunner()
        runner.respond(to: "/bin/ps", psArguments, with: ProcessResult(exitCode: 0, stdout: Data(psOutput.utf8),
                                                                       stderr: Data()))
        let processes = try await PSProcessScanner(runner: runner).scan()

        #expect(processes == [
            ScannedProcess(pid: 1, ppid: 0, tty: nil, executable: "/sbin/launchd"),
            ScannedProcess(pid: 600, ppid: 1, tty: nil, executable: "/Applications/iTerm.app/Contents/MacOS/iTerm2"),
            ScannedProcess(pid: 601, ppid: 600, tty: "ttys004", executable: "-zsh"),
            ScannedProcess(pid: 602, ppid: 601, tty: "ttys004",
                           executable: "/Users/example/.local/share/claude/versions/2.1.3"),
            ScannedProcess(pid: 603, ppid: 600, tty: nil,
                           executable: "/Applications/Visual Studio Code.app/Contents/MacOS/Electron Helper")
        ])
    }

    @Test func theScanNeverAsksForArgumentsOrEnvironment() async throws {
        let runner = FakeProcessRunner()
        runner.respond(to: "/bin/ps", psArguments, with: ProcessResult(exitCode: 0, stdout: Data(), stderr: Data()))
        _ = try await PSProcessScanner(runner: runner).scan()

        #expect(runner.recordedCalls.map(\.arguments) == [psArguments])
        let asked = runner.recordedCalls.flatMap(\.arguments).joined(separator: " ")
        for forbidden in ["args", "command", "-E", "-e ", "ucomm"] { #expect(!asked.contains(forbidden)) }
    }

    @Test func aFailingPsThrows() async {
        let runner = FakeProcessRunner()
        runner.respond(to: "/bin/ps", psArguments, with: ProcessResult(exitCode: 1, stdout: Data(), stderr: Data()))
        await #expect(throws: (any Error).self) { try await PSProcessScanner(runner: runner).scan() }
    }

    @Test func theWorkingFolderComesFromLsof() async {
        let runner = FakeProcessRunner()
        let lsof = ["-a", "-p", "602", "-d", "cwd", "-Fn"]
        runner.respond(to: "/usr/sbin/lsof", lsof,
                       with: ProcessResult(exitCode: 0, stdout: Data("p602\nfcwd\nn/code/my app\n".utf8),
                                           stderr: Data()))
        let scanner = PSProcessScanner(runner: runner)

        #expect(await scanner.workingDirectory(of: 602) == "/code/my app")
        #expect(await scanner.workingDirectory(of: 603) == nil)
    }

    @Test(arguments: [("/opt/homebrew/bin/claude", true), ("claude", true), (claudeExecutable, true),
                      ("/usr/local/bin/claudette", false), ("-zsh", false), ("/usr/bin/node", false)])
    func claudeIsRecognisedByNameOrVersionsFolder(executable: String, isClaude: Bool) {
        #expect(ScannedProcess(pid: 9, ppid: 1, tty: nil, executable: executable).isClaude == isClaude)
    }
}

@Suite struct SessionPlaceTests {
    private func rows(_ scan: [ScannedProcess], files: [[String: Any]] = [],
                      folders: [Int32: String] = [:]) async throws -> [RunningSession] {
        let home = try TempHome()
        for fields in files { try writeSessionFile(home, fields) }
        let scanner = FakeScanner(scan)
        scanner.folders.mutate { $0 = folders }
        return await SessionRegistry(root: home.root, scanner: scanner, clock: FakeClock(), profiles: { [] })
            .refresh()
    }

    @Test func aClaudeWithoutAHookFileIsALimitedRow() async throws {
        let sessions = try await rows(processTree(itermApp, claudePid: 602, tty: "ttys004"),
                                      folders: [602: "/code/app"])
        let row = try #require(sessions.first)

        #expect(sessions.count == 1)
        #expect(row.id == "pid-602")
        #expect(row.sessionId == nil)
        #expect(row.pid == 602)
        #expect(row.state == .unknown)
        #expect(row.fromProcessScanOnly)
        #expect(row.cwd == "/code/app")
        #expect(row.tty == "ttys004")
        #expect(row.place == .iterm)
        #expect(row.configDir == .unknown)
        #expect(row.accountId == nil)
    }

    @Test(arguments: [(terminalApp, SessionPlace.terminal), (itermApp, .iterm), (vscodeApp, .vscode),
                      (orcaApp, .orca), ("/Applications/kitty.app/Contents/MacOS/kitty", .other)])
    func thePlaceIsTheNearestAppAncestor(app: String, place: SessionPlace) async throws {
        let sessions = try await rows(processTree(app, claudePid: 501), files: [hookFields(id: "s1", pid: 501)])

        #expect(sessions.map(\.place) == [place])
        #expect(sessions.first?.inOrca == (place == .orca))
        #expect(sessions.first?.remote == false)
        #expect(sessions.first?.agentTeam == false)
    }

    @Test func aClaudeUnderSshdIsRemote() async throws {
        let scan = [
            ScannedProcess(pid: 1, ppid: 0, tty: nil, executable: "/sbin/launchd"),
            ScannedProcess(pid: 80, ppid: 1, tty: nil, executable: "/usr/sbin/sshd"),
            ScannedProcess(pid: 81, ppid: 80, tty: "ttys007", executable: "-zsh"),
            ScannedProcess(pid: 82, ppid: 81, tty: "ttys007", executable: claudeExecutable)
        ]
        let sessions = try await rows(scan)

        #expect(sessions.map(\.remote) == [true])
        #expect(sessions.map(\.place) == [.unknown])
    }

    @Test func aClaudeStartedByAnotherClaudeIsAnAgentTeamsSession() async throws {
        let scan = processTree(terminalApp, claudePid: 501)
            + [ScannedProcess(pid: 900, ppid: 501, tty: "ttys003", executable: claudeExecutable)]
        let sessions = try await rows(scan, files: [hookFields(id: "lead", pid: 501), hookFields(id: "mate", pid: 900)])
        let teams = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0.agentTeam) })

        #expect(teams == ["lead": false, "mate": true])
    }
}
