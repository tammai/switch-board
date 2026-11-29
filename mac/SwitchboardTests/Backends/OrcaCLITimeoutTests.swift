import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct OrcaCLITimeoutTests {
    @Test func aHungCallFailsWithTimedOutAndItsProcessIsTerminated() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.hang("account-list")
        let started = ContinuousClock.now
        await #expect(throws: OrcaError.timedOut) {
            _ = try await orca.backend(timeout: .milliseconds(500)).accountList()
        }
        #expect(ContinuousClock.now - started < .seconds(3))
        let pid = try #require(orca.hungPid("account-list"))
        #expect(await Self.processGone(pid), "the hung orca must be terminated, not left running")
    }

    @Test func aHungStatusIsInstalledNotRunning() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.hang("status")
        let state = await orca.resolver(timeout: .milliseconds(500)).resolve(useOrca: true)
        #expect(state == .installedNotRunning(.timedOut))
    }

    @Test func aHungSelectThrowsTimedOut() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.hang("account-select")
        await #expect(throws: OrcaError.timedOut) {
            try await orca.backend(timeout: .milliseconds(500)).select(BackendResolverTests.account(.system))
        }
    }

    @Test func aChildHoldingTheOutputPipeDoesNotHoldTheCaller() async throws {
        // The shell exits at once but its background child keeps stdout open for 3 s, then exits on its own.
        let script = URL(fileURLWithPath: "/bin/sh")
        let cli = OrcaCLI(executable: script, runner: TerminatingProcessRunner(), timeout: .milliseconds(500))
        let started = ContinuousClock.now
        await #expect(throws: OrcaError.timedOut) {
            _ = try await cli.run(["-c", "sleep 3 & exit 0"])
        }
        #expect(ContinuousClock.now - started < .seconds(3))
    }

    @Test func terminatingRunnerReturnsTheResultOfAProcessThatFinishes() async throws {
        let result = try await TerminatingProcessRunner().run(
            URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "printf out; printf err >&2; exit 3"],
            environment: nil)
        #expect(result.exitCode == 3)
        #expect(result.stdoutText == "out")
        #expect(String(bytes: result.stderr, encoding: .utf8) == "err")
    }

    @Test func cancellingTheRunnerSendsSIGTERM() async throws {
        let task = Task {
            try await TerminatingProcessRunner().run(
                URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", "exec sleep 30"], environment: nil)
        }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        let result = try await task.value
        #expect(result.exitCode == SIGTERM)
    }

    /// Polls for up to 3 s until `pid` no longer exists.
    static func processGone(_ pid: pid_t) async -> Bool {
        for _ in 0..<30 {
            if kill(pid, 0) != 0, errno == ESRCH { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return false
    }
}
