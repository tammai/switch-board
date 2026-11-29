import Foundation
import Testing
@testable import SwitchboardShared

/// Review round 3: the grace path never closes a pipe under a running read; System default's folder in one spelling.
@Suite struct OrcaRound3Tests {
    // MARK: R3-1

    @Test func manyGraceEndingsWithAWriterStillWritingNeitherCrashNorLeaveTheWriterRunning() async throws {
        let home = try TempHome()
        let pids = home.url.appendingPathComponent("writers.log")
        // The script exits at once; its background loop keeps writing to the pipe until the pipe is closed.
        let body = "(while :; do echo x; done) &\necho $! >> '\(pids.path)'\nexit 0"
        let script = try OrcaRound2Tests.script(body, in: home, name: "writer")
        let runner = TerminatingProcessRunner(drainGrace: 0.02)
        for _ in 0..<150 {
            let result = try await runner.run(script, arguments: [], environment: nil)
            #expect(result.exitCode == 0)
        }
        let text = try String(contentsOf: pids, encoding: .utf8)
        for pid in text.split(separator: "\n").compactMap({ pid_t($0) }) {
            #expect(await OrcaCLITimeoutTests.processGone(pid), "writer \(pid) still runs: its pipe was never closed")
        }
    }

    // MARK: R3-4

    @Test func theSystemDefaultFolderIsRecognisedInAnySpelling() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try SyncHarness.list {
            $0[path: ["result", "claude", "systemDefaultHome"]] = "/Users/fakeuser//.claude/"
            OrcaAccountListTests.editFirstAccount(&$0) { $0["home"] = "/Users/fakeuser/.claude" }
        })
        #expect(try await harness.account(orcaId: OrcaAccountListTests.idA) == nil)
        #expect(try await harness.account(orcaId: OrcaAccountListTests.idB) != nil)
    }
}
