import Foundation
import Testing
@testable import SwitchboardShared

private let vscodePath = "Library/Application Support/Code/User/settings.json"
private let claudePath = ".claude/settings.json"

// The user's own formatting: odd spacing, unsorted keys, no trailing newline, a decimal written as 5.0.
private let vscodeOriginal = "{\n    \"workbench.colorTheme\":\"Default Dark+\" ,\n  \"editor.fontSize\": 13,"
    + " \"zoom\": 5.0\n}"
private let claudeOriginal = """
{
  "model": "opus",
  "statusLine": {"type": "command", "command": "~/bin/status.sh", "padding": 0},
  "hooks": {
    "Stop": [{"hooks": [{"type": "command", "command": "say done"}]}]
  }
}

"""

@Suite struct ExactRestoreTests {
    @Test func vscodeSettingsComeBackByteForByteAfterManySwitches() throws {
        let home = try TempHome()
        try home.write(vscodeOriginal, to: vscodePath)
        let first = try home.folder("profiles/acc-1/home")
        let second = try home.folder("profiles/acc-2/home")
        try Pointer(root: home.root).write(configDir: first)
        let vscode = VSCodeEnvIntegration(root: home.root, clock: FakeClock())

        try vscode.install()
        for index in 0..<25 {
            let profile = index.isMultiple(of: 2) ? first : second
            try vscode.apply(index.isMultiple(of: 3) ? .systemDefault : .profile(profile))
        }
        #expect(try SafeFS(root: home.root, clock: FakeClock()).backups().count == 20)
        try vscode.uninstall()

        #expect(try Data(contentsOf: home.url.appendingPathComponent(vscodePath)) == Data(vscodeOriginal.utf8))
        #expect(vscode.status() == .notInstalled)
    }

    @Test(arguments: [true, false])
    func claudeSettingsComeBackByteForByteInEitherUninstallOrder(statusLineFirst: Bool) throws {
        let home = try TempHome()
        try home.write(claudeOriginal, to: claudePath)
        let statusLine = StatusLineFeedIntegration(root: home.root, clock: FakeClock())
        let hooks = SessionHooksIntegration(root: home.root, clock: FakeClock())

        try statusLine.install()
        try hooks.install()
        #expect(try home.text(claudePath) != claudeOriginal)
        if statusLineFirst {
            try statusLine.uninstall()
            try hooks.uninstall()
        } else {
            try hooks.uninstall()
            try statusLine.uninstall()
        }

        #expect(try home.text(claudePath) == claudeOriginal)
    }

    @Test func aSettingsFileThatDidNotExistIsRemovedAgain() throws {
        let home = try TempHome()
        let hooks = SessionHooksIntegration(root: home.root, clock: FakeClock())
        let statusLine = StatusLineFeedIntegration(root: home.root, clock: FakeClock())

        try hooks.install()
        try statusLine.install()
        try hooks.uninstall()
        try statusLine.uninstall()

        #expect(!home.exists(claudePath))
    }

    @Test func whatTheUserChangedMeanwhileIsKept() throws {
        let home = try TempHome()
        let file = try home.write(claudeOriginal, to: claudePath)
        let hooks = SessionHooksIntegration(root: home.root, clock: FakeClock())
        try hooks.install()

        var settings = try jsonObject(file)
        settings["model"] = "sonnet"
        try JSONSerialization.data(withJSONObject: settings).write(to: file)
        try hooks.uninstall()

        let result = try jsonObject(file)
        #expect(result["model"] as? String == "sonnet")
        let stop = try #require((result["hooks"] as? [String: Any])?["Stop"] as? [[String: Any]])
        #expect(stop.count == 1)
        #expect((result["hooks"] as? [String: Any])?.count == 1)
        #expect((result["statusLine"] as? [String: Any])?["command"] as? String == "~/bin/status.sh")
    }

    @Test func aReinstallAfterTheUserEditedTheFileRestoresTheirNewBytes() throws {
        let home = try TempHome()
        try home.write(claudeOriginal, to: claudePath)
        let hooks = SessionHooksIntegration(root: home.root, clock: FakeClock())
        try hooks.install()
        try hooks.uninstall()

        let edited = claudeOriginal.replacingOccurrences(of: "\"opus\"", with: "\"sonnet\"")
        try home.write(edited, to: claudePath)
        try hooks.install()
        try hooks.uninstall()

        #expect(try home.text(claudePath) == edited)
    }
}
