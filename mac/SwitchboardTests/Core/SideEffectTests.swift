import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct SideEffectTests {
    @Test func systemProcessRunnerReturnsExitStatusAndBothStreams() async throws {
        let result = try await SystemProcessRunner().run(
            URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "printf out; printf err >&2; exit 3"],
            environment: nil)
        #expect(result.exitCode == 3)
        #expect(result.stdoutText == "out")
        #expect(String(bytes: result.stderr, encoding: .utf8) == "err")
    }

    @Test func systemProcessRunnerPassesTheGivenEnvironmentOnly() async throws {
        let result = try await SystemProcessRunner().run(
            URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "printf \"$SB_TEST:${HOME:-none}\""],
            environment: ["SB_TEST": "yes"])
        #expect(result.stdoutText == "yes:none")
    }

    @Test func systemProcessRunnerReadsLargeOutputWithoutBlocking() async throws {
        let result = try await SystemProcessRunner().run(
            URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "head -c 300000 /dev/zero | tr '\\0' x"],
            environment: nil)
        #expect(result.exitCode == 0)
        #expect(result.stdout.count == 300_000)
    }

    @Test func aMissingExecutableThrows() async {
        await #expect(throws: (any Error).self) {
            try await SystemProcessRunner().run(URL(fileURLWithPath: "/nonexistent/tool"), arguments: [],
                                                environment: nil)
        }
    }

    @Test func tempHomeIsAFreshFolderThatIsNeverTheRealHome() throws {
        let first = try TempHome()
        let second = try TempHome()
        let realHome = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path
        #expect(first.url.path != second.url.path)
        #expect(first.url.path != realHome)
        #expect(try FileManager.default.contentsOfDirectory(atPath: first.url.path).isEmpty)
        #expect(first.root.home == first.url)
        #expect(first.root.pointerFile.path.hasPrefix(first.url.path))
        #expect(first.root.databaseFile.path.hasPrefix(first.url.path))
        #expect(first.root.backupsDir.path.hasPrefix(first.url.path))
    }

    @Test func fileSystemRootDerivesTheDocumentedPaths() {
        let root = FileSystemRoot(home: URL(fileURLWithPath: "/h"))
        #expect(root.claudeDefaultDir.path == "/h/.claude")
        #expect(root.pointerFile.path == "/h/.switchboard/active-claude-config-dir")
        #expect(root.appSupportDir.path == "/h/Library/Application Support/Switchboard")
        #expect(root.databaseFile.path == "/h/Library/Application Support/Switchboard/switchboard.db")
        #expect(root.backupsDir.path == "/h/Library/Application Support/Switchboard/backups")
        #expect(root.profilesDir.path == "/h/Library/Application Support/Switchboard/claude-profiles")
    }

    @Test func fakesRecordWhatTheyAreAsked() async throws {
        let runner = FakeProcessRunner()
        runner.respond(to: "/usr/local/bin/orca", ["--version"],
                       with: ProcessResult(exitCode: 0, stdout: Data("1.0.0".utf8), stderr: Data()))
        let scripted = try await runner.run(URL(fileURLWithPath: "/usr/local/bin/orca"), arguments: ["--version"],
                                      environment: nil)
        let missing = try await runner.run(URL(fileURLWithPath: "/usr/local/bin/orca"), arguments: ["x"],
                                           environment: nil)
        #expect(scripted.stdoutText == "1.0.0")
        #expect(missing.exitCode == 127)
        #expect(runner.recordedCalls.map(\.arguments) == [["--version"], ["x"]])

        let http = FakeHTTPClient()
        let url = try #require(URL(string: "https://example.invalid/usage"))
        http.respond(to: url, with: HTTPResponse(status: 200, headers: [:], body: Data("{}".utf8)))
        #expect(try await http.send(HTTPRequest(url: url)).status == 200)
        #expect(http.recordedRequests.map(\.url) == [url])

        let clock = FakeClock(Date(timeIntervalSince1970: 0))
        try await clock.sleep(seconds: 30)
        #expect(clock.now() == Date(timeIntervalSince1970: 30))
    }
}
