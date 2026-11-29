import Foundation
import Testing
@testable import SwitchboardShared

private func registry(_ home: TempHome, _ scanner: FakeScanner, profiles: [CodeProfile] = [],
                      clock: FakeClock = FakeClock()) -> SessionRegistry {
    SessionRegistry(root: home.root, scanner: scanner, clock: clock, profiles: { profiles })
}

private func profile(_ accountId: String, _ configDir: String) -> CodeProfile {
    CodeProfile(accountId: accountId, configDir: configDir, sharedLinks: [], shareHistory: true, status: .ready,
                lastVerifiedAt: nil)
}

private let malformations: [String: @Sendable (inout [String: Any]) -> Void] = [
    "version-2": { $0["version"] = 2 },
    "version-text": { $0["version"] = "1" },
    "bad-state": { $0["state"] = "busy" },
    "session-end": { $0["event"] = "SessionEnd" },
    "pid-one": { $0["claudePid"] = 1 },
    "pid-text": { $0["claudePid"] = "501" },
    "pid-missing": { $0["claudePid"] = nil },
    "started-null": { $0["startedAt"] = NSNull() },
    "config-null": { $0["configDir"] = NSNull() },
    "config-relative": { $0["configDir"] = "profiles/a" },
    "config-empty": { $0["configDir"] = "" },
    "cwd-number": { $0["cwd"] = 5 },
    "tty-spaces": { $0["tty"] = "tty 3" },
    "updated-missing": { $0["updatedAt"] = nil }
]

@Suite struct SessionFileTests {
    @Test func aValidHookFileIsListedWithItsStateFolderTimesAndTty() async throws {
        let home = try TempHome()
        try writeSessionFile(home, hookFields(id: "abc-1", pid: 501, state: "working", event: "UserPromptSubmit"))
        let sessions = await registry(home, FakeScanner(processTree(terminalApp, claudePid: 501))).refresh()

        #expect(sessions.count == 1)
        let row = try #require(sessions.first)
        #expect(row.id == "abc-1")
        #expect(row.sessionId == "abc-1")
        #expect(row.pid == 501)
        #expect(row.state == .working)
        #expect(row.cwd == "/code/app")
        #expect(row.transcriptPath == "/code/.claude/projects/app/abc-1.jsonl")
        #expect(row.startedAt == Date(timeIntervalSince1970: 1_764_400_000))
        #expect(row.lastActivityAt == Date(timeIntervalSince1970: 1_764_400_060))
        #expect(row.tty == "ttys003")
        #expect(row.configDir == .systemDefault)
        #expect(row.accountId == Account.systemId)
        #expect(row.place == .terminal)
        #expect(!row.fromProcessScanOnly)
    }

    @Test func eachHookStateMapsToItsSessionState() async throws {
        let home = try TempHome()
        try writeSessionFile(home, hookFields(id: "a", pid: 501, state: "idle", event: "Stop"))
        try writeSessionFile(home, hookFields(id: "b", pid: 502, state: "working", event: "UserPromptSubmit"))
        try writeSessionFile(home, hookFields(id: "c", pid: 503, state: "needs_you", event: "Notification"))
        let scan = processTree(terminalApp, claudePid: 501) + processTree(terminalApp, claudePid: 502)
            + processTree(terminalApp, claudePid: 503)
        let sessions = await registry(home, FakeScanner(scan)).refresh()

        let states = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0.state) })
        #expect(states == ["a": .idle, "b": .working, "c": .needsYou])
    }

    @Test func aConfigDirMapsToTheProfileWithTheSameRealPath() async throws {
        let home = try TempHome()
        let profileDir = home.url.appendingPathComponent("profiles/acc-1/home")
        try FileManager.default.createDirectory(at: profileDir, withIntermediateDirectories: true)
        let alias = home.url.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias,
                                                   withDestinationURL: home.url.appendingPathComponent("profiles"))
        try writeSessionFile(home, hookFields(id: "a", pid: 501, configDir: alias.path + "/acc-1/home/"))
        try writeSessionFile(home, hookFields(id: "b", pid: 502, configDir: home.root.claudeDefaultDir.path))
        try writeSessionFile(home, hookFields(id: "c", pid: 503, configDir: "/elsewhere/claude"))
        let scan = processTree(terminalApp, claudePid: 501) + processTree(terminalApp, claudePid: 502)
            + processTree(terminalApp, claudePid: 503)
        let sessions = await registry(home, FakeScanner(scan), profiles: [profile("acc-1", profileDir.path)]).refresh()
        let byId = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })

        #expect(byId["a"]?.accountId == "acc-1")
        #expect(byId["a"]?.configDir == .path(alias.path + "/acc-1/home/"))
        #expect(byId["b"]?.accountId == Account.systemId)
        #expect(byId["b"]?.configDir == .systemDefault)
        #expect(byId["c"]?.accountId == nil)
        #expect(byId["c"]?.configDir == .path("/elsewhere/claude"))
    }

    @Test(arguments: ["version-2", "version-text", "bad-state", "session-end", "pid-one", "pid-text",
                      "pid-missing", "started-null", "config-null", "config-relative", "config-empty", "cwd-number",
                      "tty-spaces", "updated-missing"])
    func aMalformedFieldSkipsTheFile(name: String) async throws {
        let home = try TempHome()
        var fields = hookFields(id: name, pid: 501)
        malformations[name]?(&fields)
        try writeSessionFile(home, fields)
        let sessions = await registry(home, FakeScanner(processTree(terminalApp, claudePid: 501))).refresh()

        #expect(sessions.allSatisfy { $0.fromProcessScanOnly }, "\(name)")
    }

    @Test func filesThatAreNotOneValidSessionAreSkipped() async throws {
        let home = try TempHome()
        let dir = home.root.switchboardDir.appendingPathComponent("sessions")
        try writeSessionFile(home, hookFields(id: "other", pid: 501), name: "mismatch")
        try writeSessionFile(home, hookFields(id: "bad id!", pid: 501), name: "bad id!")
        try Data("not json".utf8).write(to: dir.appendingPathComponent("garbage.json"))
        try Data("[1]".utf8).write(to: dir.appendingPathComponent("array.json"))
        var big = hookFields(id: "big", pid: 501)
        big["padding"] = String(repeating: "x", count: 70_000)
        try writeSessionFile(home, big)
        try writeSessionFile(home, hookFields(id: "good", pid: 501))
        let sessions = await registry(home, FakeScanner(processTree(terminalApp, claudePid: 501))).refresh()

        #expect(sessions.map(\.id) == ["good"])
    }

    @Test func aSymlinkedFileOrSessionsFolderIsNotRead() async throws {
        let home = try TempHome()
        let elsewhere = home.url.appendingPathComponent("elsewhere/s1.json")
        try FileManager.default.createDirectory(at: elsewhere.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: hookFields(id: "s1", pid: 501)).write(to: elsewhere)
        let dir = home.root.switchboardDir.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: dir.appendingPathComponent("s1.json"),
                                                   withDestinationURL: elsewhere)
        let scanner = FakeScanner(processTree(terminalApp, claudePid: 501))
        #expect(await registry(home, scanner).refresh().allSatisfy { $0.fromProcessScanOnly })

        try FileManager.default.removeItem(at: dir)
        try FileManager.default.createSymbolicLink(at: dir, withDestinationURL: elsewhere.deletingLastPathComponent())
        #expect(await registry(home, scanner).refresh().allSatisfy { $0.fromProcessScanOnly })
    }
}
