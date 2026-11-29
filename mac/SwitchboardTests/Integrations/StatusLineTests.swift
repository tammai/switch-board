import CryptoKit
import Foundation
import Testing
@testable import SwitchboardShared

private let claudePath = ".claude/settings.json"
private let wrapperPath = ".switchboard/bin/switchboard-statusline"

private func statusLine(_ home: TempHome) throws -> [String: Any]? {
    try jsonObject(home.url.appendingPathComponent(claudePath))["statusLine"] as? [String: Any]
}

@Suite struct StatusLineInstallTests {
    @Test func theUsersCommandIsChainedAndItsOtherKeysStay() throws {
        let home = try TempHome()
        let original = "{\"statusLine\": {\"type\": \"command\", \"command\": \"~/bin/it's.sh --x\", \"padding\": 2}}"
        try home.write(original, to: claudePath)
        let integration = StatusLineFeedIntegration(root: home.root, clock: FakeClock())

        try integration.install()

        let wrapper = home.url.appendingPathComponent(wrapperPath).path
        let value = try #require(try statusLine(home))
        #expect(value["command"] as? String == shQuoted(wrapper) + " " + shQuoted("~/bin/it's.sh --x"))
        #expect(value["padding"] as? Int == 2)
        #expect(value["type"] as? String == "command")
        #expect(FileManager.default.isExecutableFile(atPath: wrapper))

        try integration.uninstall()
        #expect(try home.text(claudePath) == original)
        #expect(!home.exists(wrapperPath))
    }

    @Test func withoutAStatusLineTheWrapperRunsAlone() throws {
        let home = try TempHome()
        try home.write("{\"model\": \"opus\"}", to: claudePath)

        try StatusLineFeedIntegration(root: home.root, clock: FakeClock()).install()

        let wrapper = home.url.appendingPathComponent(wrapperPath).path
        #expect(try statusLine(home)?["command"] as? String == shQuoted(wrapper))
        #expect(try statusLine(home)?["type"] as? String == "command")
    }

    @Test(arguments: ["{\"type\": \"text\", \"text\": \"hi\"}", "{\"type\": \"command\", \"command\": 5}", "\"echo\""])
    func aStatusLineOfAnotherShapeIsRefused(shape: String) throws {
        let home = try TempHome()
        let original = "{\"statusLine\": \(shape)}"
        let file = try home.write(original, to: claudePath)
        let integration = StatusLineFeedIntegration(root: home.root, clock: FakeClock())

        #expect(throws: IntegrationError.userOwned(path: file.path)) { try integration.install() }
        #expect(try home.text(claudePath) == original)
    }
}

private func payload(fiveHour: Double) -> String {
    """
    {"session_id": "s-1", "model": {"id": "claude-opus", "display_name": null},
     "rate_limits": {"five_hour": {"used_percentage": \(fiveHour), "resets_at": 1764403600},
                     "seven_day": {"used_percentage": 41, "resets_at": 1764900000}, "extra": null}}
    """
}

@Suite struct StatusLineWrapperTests {
    private func installed() throws -> TempHome {
        let home = try TempHome()
        try StatusLineFeedIntegration(root: home.root, clock: FakeClock()).install()
        return home
    }

    private func runWrapper(_ home: TempHome, input: String, userCommand: String?, configDir: String?) async throws
        -> ProcessResult {
        let wrapper = shQuoted(home.url.appendingPathComponent(wrapperPath).path)
        let command = wrapper + (userCommand.map { " " + shQuoted($0) } ?? "")
        return try await home.runPiped(command, input: input, env: configDir.map { ["CLAUDE_CONFIG_DIR": $0] } ?? [:])
    }

    @Test func theFeedFileForTheConfigDirHoldsRateLimitsVerbatim() async throws {
        let home = try installed()
        let profile = try home.folder("profiles/acc-1/home").path

        let result = try await runWrapper(home, input: payload(fiveHour: 12.5), userCommand: nil, configDir: profile)

        #expect(result.exitCode == 0)
        #expect(result.stdout.isEmpty)
        let feed = StatusLineFeed.feedFile(configDirPath: profile, root: home.root)
        let digest = SHA256.hash(data: Data(profile.utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(feed.lastPathComponent == String(digest.prefix(16)) + ".json")
        #expect(feed.deletingLastPathComponent().path == home.url.appendingPathComponent(".switchboard/usage").path)
        let written = try jsonObject(feed)
        let expected = try #require(try jsonObject(payload(fiveHour: 12.5))["rate_limits"] as? NSDictionary)
        #expect(written["rate_limits"] as? NSDictionary == expected)
        #expect(written["configDir"] as? String == profile)
        #expect(written["version"] as? Int == 1)
        #expect(written["writtenAt"] is Int)
        let fixture = try jsonObject(integrationFixtures.appendingPathComponent("usage-feed.json"))
        #expect(Set(written.keys) == Set(fixture.keys))
        let mode = try FileManager.default.attributesOfItem(atPath: feed.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func withoutAConfigDirTheDefaultFolderIsUsed() async throws {
        let home = try installed()

        _ = try await runWrapper(home, input: payload(fiveHour: 3), userCommand: nil, configDir: nil)

        let feed = StatusLineFeed.feedFile(configDirPath: nil, root: home.root)
        #expect(feed == StatusLineFeed.feedFile(configDirPath: home.root.claudeDefaultDir.path + "/", root: home.root))
        #expect(try jsonObject(feed)["configDir"] as? String == home.root.claudeDefaultDir.path)
    }

    @Test func aSecondRunWithin15SecondsDoesNotRewriteTheFeed() async throws {
        let home = try installed()
        let profile = try home.folder("profiles/acc-1/home").path
        let feed = StatusLineFeed.feedFile(configDirPath: profile, root: home.root)

        _ = try await runWrapper(home, input: payload(fiveHour: 10), userCommand: nil, configDir: profile)
        _ = try await runWrapper(home, input: payload(fiveHour: 20), userCommand: nil, configDir: profile)
        #expect(try ((jsonObject(feed)["rate_limits"] as? [String: Any])?["five_hour"] as? [String: Any])?[
            "used_percentage"] as? Double == 10)

        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-16)],
                                              ofItemAtPath: feed.path)
        _ = try await runWrapper(home, input: payload(fiveHour: 30), userCommand: nil, configDir: profile)
        #expect(try ((jsonObject(feed)["rate_limits"] as? [String: Any])?["five_hour"] as? [String: Any])?[
            "used_percentage"] as? Double == 30)
    }

    @Test func aPayloadWithoutRateLimitsWritesNothing() async throws {
        let home = try installed()

        let result = try await runWrapper(home, input: "{\"session_id\": \"s-1\"}", userCommand: "echo mine",
                                          configDir: nil)

        #expect(result.stdoutText == "mine\n")
        #expect(!home.exists(".switchboard/usage"))
    }

    @Test func theUsersCommandGetsTheSameInputAndOwnsTheOutputAndStatus() async throws {
        let home = try installed()
        let input = payload(fiveHour: 50) + "\n\n"

        let command = "cat > \"$HOME/seen\"; echo 'my line'; exit 3"
        let result = try await runWrapper(home, input: input, userCommand: command, configDir: nil)

        #expect(result.stdoutText == "my line\n")
        #expect(result.exitCode == 3)
        #expect(try home.text("seen") == input)
    }

    @Test func noTempFilesAreLeftBehind() async throws {
        let home = try installed()

        _ = try await runWrapper(home, input: payload(fiveHour: 1), userCommand: nil, configDir: nil)

        let usage = home.url.appendingPathComponent(".switchboard/usage")
        let names = try FileManager.default.contentsOfDirectory(atPath: usage.path)
        #expect(names.count == 1)
        #expect(names.allSatisfy { $0.hasSuffix(".json") && !$0.hasPrefix(".") })
    }
}
