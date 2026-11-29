import Foundation
import Testing
@testable import SwitchboardShared

private let claudePath = ".claude/settings.json"
private let hookPath = ".switchboard/bin/switchboard-session-hook"
private let events = ["SessionStart", "UserPromptSubmit", "Stop", "SessionEnd", "Notification"]

private let userSettings = """
{
  "hooks": {
    "Stop": [{"hooks": [{"type": "command", "command": "say done"}]}],
    "PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "~/guard.sh"}]}]
  }
}
"""

private func hooks(_ home: TempHome) throws -> [String: [[String: Any]]] {
    let settings = try jsonObject(home.url.appendingPathComponent(claudePath))
    return try #require(settings["hooks"] as? [String: [[String: Any]]])
}

private func ourGroup(_ home: TempHome) -> NSDictionary {
    let command = shQuoted(home.url.appendingPathComponent(hookPath).path)
    return ["hooks": [["type": "command", "command": command]]] as NSDictionary
}

@Suite struct SessionHooksInstallTests {
    @Test func switchboardsGroupGoesAfterTheUsersOwnForEachEvent() throws {
        let home = try TempHome()
        try home.write(userSettings, to: claudePath)
        let integration = SessionHooksIntegration(root: home.root, clock: FakeClock())

        try integration.install()

        let installed = try hooks(home)
        for event in events {
            let groups = try #require(installed[event])
            #expect(groups.last as NSDictionary? == ourGroup(home), "\(event)")
        }
        #expect(installed["Stop"]?.count == 2)
        #expect((installed["Stop"]?.first?["hooks"] as? [[String: String]])?.first?["command"] == "say done")
        #expect(installed["PreToolUse"]?.count == 1)
        #expect(FileManager.default.isExecutableFile(atPath: home.url.appendingPathComponent(hookPath).path))
    }

    @Test func uninstallRemovesOnlySwitchboardsGroups() throws {
        let home = try TempHome()
        try home.write(userSettings, to: claudePath)
        let integration = SessionHooksIntegration(root: home.root, clock: FakeClock())
        try integration.install()

        try integration.uninstall()

        #expect(try home.text(claudePath) == userSettings)
        #expect(!home.exists(hookPath))
    }

    @Test func aSwitchboardGroupEditedByHandIsRefused() throws {
        let home = try TempHome()
        let file = try home.write(userSettings, to: claudePath)
        let integration = SessionHooksIntegration(root: home.root, clock: FakeClock())
        try integration.install()
        let command = shQuoted(home.url.appendingPathComponent(hookPath).path)
        let edited = try home.text(claudePath).replacingOccurrences(of: jsonEscaped(command),
                                                                    with: jsonEscaped(command + " --verbose"))
        try home.write(edited, to: claudePath)

        #expect(throws: IntegrationError.editedByHand(path: file.path)) { try integration.uninstall() }
        #expect(try home.text(claudePath) == edited)
        #expect(integration.status() != .installed)
    }

    @Test func hooksThatAreNotAnObjectAreRefused() throws {
        let home = try TempHome()
        let file = try home.write("{\"hooks\": []}", to: claudePath)
        let integration = SessionHooksIntegration(root: home.root, clock: FakeClock())

        #expect(throws: IntegrationError.userOwned(path: file.path)) { try integration.install() }
        #expect(try home.text(claudePath) == "{\"hooks\": []}")
    }
}

/// How JSONSerialization writes `text` inside a JSON string (with `/` unescaped, as SafeFS writes it).
private func jsonEscaped(_ text: String) -> String {
    text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
}

private func hookPayload(_ event: String, session: String = "8f2c1d3e-0000-4000-8000-000000000001",
                         extra: String = "") -> String {
    """
    {"session_id": "\(session)", "transcript_path": "/Users/example/.claude/projects/p/\(session).jsonl",
     "cwd": "/Users/example/code/my \\"app\\"", "hook_event_name": "\(event)"\(extra)}
    """
}

private func runHook(_ home: TempHome, _ input: String, configDir: String? = nil) async throws -> ProcessResult {
    try await home.runPiped(shQuoted(home.url.appendingPathComponent(hookPath).path), input: input,
                            env: configDir.map { ["CLAUDE_CONFIG_DIR": $0] } ?? [:])
}

private func installedHooks() throws -> TempHome {
    let home = try TempHome()
    try SessionHooksIntegration(root: home.root, clock: FakeClock()).install()
    return home
}

private let sessionFile = ".switchboard/sessions/8f2c1d3e-0000-4000-8000-000000000001.json"

@Suite struct SessionHookScriptTests {
    @Test func eachEventRecordsTheSessionsStateAndSessionEndRemovesIt() async throws {
        let home = try installedHooks()
        let profile = try home.folder("profiles/acc-1/home").path
        let file = home.url.appendingPathComponent(sessionFile)

        _ = try await runHook(home, hookPayload("SessionStart", extra: ", \"source\": \"startup\""), configDir: profile)
        let started = try jsonObject(file)
        #expect(started["state"] as? String == "idle")
        #expect(started["startedAt"] as? Int == started["updatedAt"] as? Int)
        #expect(started["cwd"] as? String == "/Users/example/code/my \"app\"")
        #expect(started["configDir"] as? String == profile)
        #expect(started["sessionId"] as? String == "8f2c1d3e-0000-4000-8000-000000000001")
        #expect(started["transcriptPath"] as? String
                == "/Users/example/.claude/projects/p/8f2c1d3e-0000-4000-8000-000000000001.jsonl")
        #expect(started["claudePid"] is Int)
        let fixture = try jsonObject(integrationFixtures.appendingPathComponent("session.json"))
        #expect(Set(started.keys).isSubset(of: Set(fixture.keys)))

        let steps = [("UserPromptSubmit", ", \"prompt\": \"TOPSECRETPROMPT please\"", "working"),
                     ("Notification", ", \"message\": \"NEEDSYOUMESSAGE\"", "needs_you"),
                     ("Stop", ", \"stop_hook_active\": false", "idle")]
        for (event, extra, state) in steps {
            let result = try await runHook(home, hookPayload(event, extra: extra), configDir: profile)
            #expect(result.exitCode == 0)
            #expect(result.stdout.isEmpty)
            let record = try jsonObject(file)
            #expect(record["state"] as? String == state, "\(event)")
            #expect(record["event"] as? String == event)
            #expect(record["startedAt"] as? Int == started["startedAt"] as? Int)
            let raw = try home.text(sessionFile)
            #expect(!raw.contains("TOPSECRETPROMPT") && !raw.contains("NEEDSYOUMESSAGE"))
        }
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)

        _ = try await runHook(home, hookPayload("SessionEnd", extra: ", \"reason\": \"exit\""), configDir: profile)
        #expect(!home.exists(sessionFile))
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.url.appendingPathComponent(
            ".switchboard/sessions").path).isEmpty)
    }

    @Test func aSessionStartedBeforeTheHooksHasNoStartTimeAndNoConfigDirMeansSystemDefault() async throws {
        let home = try installedHooks()

        _ = try await runHook(home, hookPayload("UserPromptSubmit", extra: ", \"prompt\": \"hi\""))

        let record = try jsonObject(home.url.appendingPathComponent(sessionFile))
        #expect(record["startedAt"] == nil)
        #expect(record["configDir"] == nil)
        #expect(record["state"] as? String == "working")
    }
}

@Suite struct SessionHookInputTests {
    @Test(arguments: [
        hookPayload("SessionStart", session: "../../escaped"),
        hookPayload("SessionStart", session: ""),
        hookPayload("SessionStart", session: String(repeating: "a", count: 129)),
        hookPayload("SessionStart", session: "a b"),
        "{\"session_id\": 42, \"hook_event_name\": \"SessionStart\"}",
        hookPayload("PreToolUse"),
        hookPayload("../SessionStart"),
        "not json at all",
        ""
    ])
    func badInputWritesNothingPrintsNothingAndExitsZero(input: String) async throws {
        let home = try installedHooks()

        let result = try await runHook(home, input)

        #expect(result.exitCode == 0)
        #expect(result.stdout.isEmpty)
        #expect(result.stderr.isEmpty)
        let sessions = home.url.appendingPathComponent(".switchboard/sessions")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: sessions.path)) ?? []
        #expect(names.isEmpty, "\(names)")
        #expect(!home.exists("escaped.json"))
        #expect(!home.exists(".switchboard/escaped.json"))
        #expect(!FileManager.default.fileExists(atPath: home.url.deletingLastPathComponent()
            .appendingPathComponent("escaped.json").path))
    }

    @Test func aMissingSessionsFolderOrOtherFailureStillExitsZero() async throws {
        let home = try installedHooks()
        try home.write("not a folder", to: ".switchboard/sessions")

        let result = try await runHook(home, hookPayload("SessionStart"))

        #expect(result.exitCode == 0)
        #expect(result.stdout.isEmpty)
        #expect(result.stderr.isEmpty)
    }
}
