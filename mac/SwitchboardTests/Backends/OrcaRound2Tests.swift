import Foundation
import Testing
@testable import SwitchboardShared

/// Answers each call with the next scripted stdout after its delay.
final class SequencedRunner: ProcessRunner, @unchecked Sendable {
    private let answers: LockedBox<[(delay: Duration, stdout: Data)]>

    init(_ answers: [(delay: Duration, stdout: Data)]) { self.answers = LockedBox(answers) }

    func run(_ executable: URL, arguments: [String], environment: [String: String]?) async throws -> ProcessResult {
        var next: (delay: Duration, stdout: Data)?
        answers.mutate { if !$0.isEmpty { next = $0.removeFirst() } }
        guard let next else { return ProcessResult(exitCode: 127, stdout: Data(), stderr: Data()) }
        try await Task.sleep(for: next.delay)
        return ProcessResult(exitCode: 0, stdout: next.stdout, stderr: Data())
    }
}

/// Review round 2: reads queued with their applies, calls that end when orca does, the pointer kept in step.
@Suite struct OrcaRound2Tests {
    static let idA = OrcaAccountListTests.idA
    static let idB = OrcaAccountListTests.idB

    static func selectingData(_ id: String?) throws -> Data {
        var object = try OrcaFixtures.object("account-list.json")
        object[path: ["result", "claude", "activeAccountId"]] = id ?? NSNull()
        object[path: ["result", "claude", "activeAccountIdsByRuntime", "host"]] = id ?? NSNull()
        return try OrcaFixtures.encode(object)
    }

    static func script(_ body: String, in home: TempHome, name: String) throws -> URL {
        let url = try home.write("#!/bin/sh\n" + body + "\n", to: "bin/\(name)")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    // MARK: N1 a slow read can't land after a newer one

    @Test func aSlowEarlierReadIsAppliedBeforeAFasterLaterOne() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try OrcaSyncActiveTests.selecting(nil))
        let runner = SequencedRunner([(.milliseconds(600), try Self.selectingData(Self.idA)),
                                      (.zero, try Self.selectingData(Self.idB))])
        let backend = OrcaBackend(cli: OrcaCLI(executable: URL(fileURLWithPath: "/fake/orca"), runner: runner))
        let sync = harness.sync
        let first = Task { try await sync.sync(using: backend) }
        try await Task.sleep(for: .milliseconds(150))
        _ = try await sync.sync(using: backend)
        _ = try await first.value
        let second = try #require(try await harness.account(orcaId: Self.idB))
        #expect(try await harness.vault.activeState(.code)?.accountId == second.id)
        let home = "\(OrcaAccountListTests.profiles)/\(Self.idB)/home"
        #expect(Pointer(root: harness.home.root).read() == .profile(URL(fileURLWithPath: home)))
    }

    // MARK: N2 a call ends when orca exits, even if something else keeps its pipe

    @Test func aCallEndsWhenOrcaExitsThoughAChildKeepsThePipe() async throws {
        let home = try TempHome()
        let okEnvelope = #"{"id":"x","ok":true,"result":{}}"#
        let script = try Self.script("printf '%s' '\(okEnvelope)'\nsleep 3 &\nexit 0", in: home, name: "launcher")
        let cli = OrcaCLI(executable: script, runner: TerminatingProcessRunner(), timeout: .seconds(2.5))
        let started = ContinuousClock.now
        _ = try await cli.run(["status", "--json"])
        _ = try await cli.run(["status", "--json"])
        #expect(ContinuousClock.now - started < .seconds(4))
    }

    // MARK: M2 / N4 a stuck orca, timed out or cancelled, is not started again while it lives

    @Test func aTimedOutOrcaThatIgnoresSIGTERMIsNotStartedAgain() async throws {
        let home = try TempHome()
        let marker = home.url.appendingPathComponent("starts.log")
        let script = try Self.script("trap '' TERM\necho x >> '\(marker.path)'\nsleep 3", in: home, name: "stuck")
        let cli = OrcaCLI(executable: script, runner: TerminatingProcessRunner(), timeout: .milliseconds(700))
        await #expect(throws: OrcaError.timedOut) { _ = try await cli.run(["status", "--json"]) }
        let started = ContinuousClock.now
        await #expect(throws: OrcaError.timedOut) { _ = try await cli.run(["status", "--json"]) }
        #expect(ContinuousClock.now - started < .milliseconds(300))
        let starts = (try? String(contentsOf: marker, encoding: .utf8))?.split(separator: "\n").count ?? 0
        #expect(starts <= 1)
    }

    @Test func aCancelledCallToAStuckOrcaBlocksTheNextOne() async throws {
        let home = try TempHome()
        let marker = home.url.appendingPathComponent("starts.log")
        let script = try Self.script("trap '' TERM\necho x >> '\(marker.path)'\nsleep 3", in: home, name: "stuck")
        let cli = OrcaCLI(executable: script, runner: TerminatingProcessRunner(), timeout: .seconds(5))
        let task = Task { try await cli.run(["status", "--json"]) }
        try await Task.sleep(for: .milliseconds(400))
        task.cancel()
        _ = try? await task.value
        let started = ContinuousClock.now
        await #expect(throws: OrcaError.timedOut) { _ = try await cli.run(["status", "--json"]) }
        #expect(ContinuousClock.now - started < .milliseconds(300))
        let starts = (try? String(contentsOf: marker, encoding: .utf8))?.split(separator: "\n").count ?? 0
        #expect(starts <= 1)
    }

    // MARK: N3 the pointer and the active state never drift apart unrepaired

    @Test func aFailedActiveStateSaveRollsThePointerBack() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try OrcaSyncActiveTests.selecting(nil))
        await harness.sync.failActiveStateSavesForTesting(true)
        _ = await harness.sync.apply(try OrcaSyncActiveTests.selecting(Self.idA))
        #expect(Pointer(root: harness.home.root).read() == .systemDefault)
    }

    @Test func aMovedHomeWhosePointerWriteFailedIsRetried() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try OrcaSyncActiveTests.selecting(nil))
        _ = await harness.sync.apply(try OrcaSyncActiveTests.selecting(Self.idA))
        let newHome = "\(OrcaAccountListTests.profiles)/moved/home"
        let moved = try SyncHarness.list {
            $0[path: ["result", "claude", "activeAccountId"]] = Self.idA
            $0[path: ["result", "claude", "activeAccountIdsByRuntime", "host"]] = Self.idA
            OrcaAccountListTests.editFirstAccount(&$0) { $0["home"] = newHome }
        }
        // A folder where the pointer file must be makes the rename onto it fail.
        let pointerFile = harness.home.root.pointerFile
        try FileManager.default.removeItem(at: pointerFile)
        try FileManager.default.createDirectory(at: pointerFile.appendingPathComponent("blocker"),
                                                withIntermediateDirectories: true)
        _ = await harness.sync.apply(moved)
        #expect(Pointer(root: harness.home.root).read() != .profile(URL(fileURLWithPath: newHome)))
        try FileManager.default.removeItem(at: pointerFile)
        _ = await harness.sync.apply(moved)
        #expect(Pointer(root: harness.home.root).read() == .profile(URL(fileURLWithPath: newHome)))
    }

    // MARK: N5 a repeating problem is logged once

    @Test func anAccountListedTwiceIsLoggedOnce() async throws {
        let sink = LogSink()
        let harness = try SyncHarness(log: sink.log)
        let list = try SyncHarness.list {
            var accounts = $0[path: ["result", "claude", "accounts"]] as? [[String: Any]] ?? []
            accounts.append(accounts[0])
            $0[path: ["result", "claude", "accounts"]] = accounts
        }
        for _ in 0..<3 { _ = await harness.sync.apply(list) }
        #expect(sink.lines.filter { $0.contains("listed twice") }.count == 1)
    }

    // MARK: N6 an Orca home that is the System default's folder

    @Test func anAccountWhoseHomeIsTheSystemDefaultFolderIsNotAdded() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try SyncHarness.list {
            OrcaAccountListTests.editFirstAccount(&$0) { $0["home"] = "/Users/fakeuser/.claude" }
        })
        #expect(try await harness.account(orcaId: Self.idA) == nil)
        #expect(try await harness.account(orcaId: Self.idB) != nil)
    }
}
