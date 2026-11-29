import Foundation
import Testing
@testable import SwitchboardShared

private func bytes(_ url: URL) throws -> Data { try Data(contentsOf: url) }

private func json(_ url: URL) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: bytes(url)) as? NSDictionary)
}

private let original = """
{
  "model": "opus",
  "statusLine": { "type": "command", "command": "~/bin/status.sh" },
  "hooks": { "Stop": [] }
}
"""

private let path = ["env", "CLAUDE_CONFIG_DIR"]
private let ours = JSONValue.string("/tmp/profiles/acc-1/home")

@Suite struct SafeFSJSONTests {
    @Test func settingAnOwnedKeyKeepsEveryOtherKey() throws {
        let home = try TempHome()
        let file = try home.write(original, to: ".claude/settings.json")
        let safeFS = SafeFS(root: home.root, clock: FakeClock())

        _ = try safeFS.setOwnedKey(path, to: ours, in: file, previous: nil)

        let result = try json(file)
        #expect(result["model"] as? String == "opus")
        #expect((result["statusLine"] as? NSDictionary)?["command"] as? String == "~/bin/status.sh")
        #expect((result["hooks"] as? NSDictionary)?["Stop"] as? NSArray == [])
        #expect((result["env"] as? NSDictionary)?["CLAUDE_CONFIG_DIR"] as? String == "/tmp/profiles/acc-1/home")
        #expect(try safeFS.ownedValue(path, in: file) == ours)
    }

    @Test func uninstallRestoresTheOriginalBytesWhenNothingElseChanged() throws {
        let home = try TempHome()
        let file = try home.write(original, to: ".claude/settings.json")
        let safeFS = SafeFS(root: home.root, clock: FakeClock())

        let backup = try safeFS.setOwnedKey(path, to: ours, in: file, previous: nil)
        let next = JSONValue.string("/tmp/profiles/acc-2/home")
        _ = try safeFS.setOwnedKey(path, to: next, in: file, previous: ours)
        _ = try safeFS.removeOwnedKey(path, in: file, expected: next, installBackup: backup)

        #expect(try bytes(file) == Data(original.utf8))
    }

    @Test func uninstallRemovesOnlyTheOwnedKeyWhenTheUserChangedSomethingElse() throws {
        let home = try TempHome()
        let file = try home.write(original, to: ".claude/settings.json")
        let safeFS = SafeFS(root: home.root, clock: FakeClock())
        let backup = try safeFS.setOwnedKey(path, to: ours, in: file, previous: nil)

        let edited = try json(file).mutableCopy() as? NSMutableDictionary
        edited?["model"] = "sonnet"
        try JSONSerialization.data(withJSONObject: try #require(edited)).write(to: file)

        _ = try safeFS.removeOwnedKey(path, in: file, expected: ours, installBackup: backup)

        let result = try json(file)
        #expect(result["model"] as? String == "sonnet")
        #expect(result["env"] == nil)
        #expect((result["statusLine"] as? NSDictionary)?["type"] as? String == "command")
    }

    @Test func aFileThatDidNotExistIsRemovedAgainOnUninstall() throws {
        let home = try TempHome()
        let file = home.url.appendingPathComponent("Library/Application Support/Code/User/settings.json")
        let safeFS = SafeFS(root: home.root, clock: FakeClock())

        let backup = try safeFS.setOwnedKey(path, to: ours, in: file, previous: nil)
        _ = try safeFS.removeOwnedKey(path, in: file, expected: ours, installBackup: backup)

        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aHandEditedOwnedValueIsRefusedWithoutWriting() throws {
        let home = try TempHome()
        let file = try home.write(original, to: ".claude/settings.json")
        let safeFS = SafeFS(root: home.root, clock: FakeClock())
        let backup = try safeFS.setOwnedKey(path, to: ours, in: file, previous: nil)
        let edited = try String(contentsOf: file, encoding: .utf8)
            .replacingOccurrences(of: "acc-1", with: "mine")
        try Data(edited.utf8).write(to: file)
        let mine = JSONValue.string("/tmp/profiles/mine/home")

        #expect(throws: SafeFSError.ownedKeyEditedByHand(found: mine, expected: ours)) {
            try safeFS.setOwnedKey(path, to: .string("/x"), in: file, previous: ours)
        }
        #expect(throws: SafeFSError.ownedKeyEditedByHand(found: mine, expected: ours)) {
            try safeFS.removeOwnedKey(path, in: file, expected: ours, installBackup: backup)
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == edited)
    }

    @Test func anExistingValueIsNotOverwrittenWhenNoPreviousValueIsKnown() throws {
        let home = try TempHome()
        let file = try home.write("{\"env\":{\"CLAUDE_CONFIG_DIR\":\"/mine\"}}", to: "settings.json")
        #expect(throws: SafeFSError.ownedKeyEditedByHand(found: .string("/mine"), expected: nil)) {
            try SafeFS(root: home.root, clock: FakeClock()).setOwnedKey(path, to: ours, in: file, previous: nil)
        }
    }

    @Test(arguments: [
        "{\n  // comment\n  \"a\": 1\n}",
        "{ not json",
        "[1, 2]",
        "{\"env\": \"a string, not an object\"}"
    ])
    func unparseableOrUnexpectedJSONIsRefusedWithoutWriting(content: String) throws {
        let home = try TempHome()
        let file = try home.write(content, to: "settings.json")
        #expect(throws: SafeFSError.self) {
            try SafeFS(root: home.root, clock: FakeClock()).setOwnedKey(path, to: ours, in: file, previous: nil)
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == content)
    }
}
