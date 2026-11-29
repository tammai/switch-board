import Foundation
import Testing
@testable import SwitchboardShared

private let settingsPath = "Library/Application Support/Code/User/settings.json"
private let key = "claudeCode.environmentVariables"

private func environment(_ home: TempHome) throws -> [[String: String]]? {
    try jsonObject(home.url.appendingPathComponent(settingsPath))[key] as? [[String: String]]
}

@Suite struct VSCodeEnvTests {
    @Test func theEntryFollowsTheTargetAndEverythingElseStays() throws {
        let home = try TempHome()
        try home.write("""
        {"editor.fontSize": 13, "\(key)": [{"name": "FOO", "value": "1"}]}
        """, to: settingsPath)
        let first = try home.folder("profiles/acc-1/home")
        let second = try home.folder("profiles/acc-2/home")
        try Pointer(root: home.root).write(configDir: first)
        let vscode = VSCodeEnvIntegration(root: home.root, clock: FakeClock())

        try vscode.install()
        #expect(try environment(home) == [["name": "FOO", "value": "1"],
                                          ["name": "CLAUDE_CONFIG_DIR", "value": first.path]])

        try vscode.apply(.profile(second))
        #expect(try environment(home) == [["name": "FOO", "value": "1"],
                                          ["name": "CLAUDE_CONFIG_DIR", "value": second.path]])

        try vscode.apply(.systemDefault)
        #expect(try environment(home) == [["name": "FOO", "value": "1"]])

        try vscode.apply(.profile(first))
        #expect(try environment(home) == [["name": "FOO", "value": "1"],
                                          ["name": "CLAUDE_CONFIG_DIR", "value": first.path]])
        #expect(try jsonObject(home.url.appendingPathComponent(settingsPath))["editor.fontSize"] as? Int == 13)
        #expect(vscode.status() == .installed)
    }

    @Test func systemDefaultLeavesNoKeyBehind() throws {
        let home = try TempHome()
        try home.write("{\"editor.fontSize\": 13}", to: settingsPath)
        try Pointer(root: home.root).write(configDir: try home.folder("profiles/acc-1/home"))
        let vscode = VSCodeEnvIntegration(root: home.root, clock: FakeClock())

        try vscode.install()
        try vscode.apply(.systemDefault)

        #expect(try jsonObject(home.url.appendingPathComponent(settingsPath))[key] == nil)
    }

    @Test func aMissingSettingsFileIsCreatedForAProfile() throws {
        let home = try TempHome()
        let profile = try home.folder("profiles/acc-1/home")
        try Pointer(root: home.root).write(configDir: profile)

        try VSCodeEnvIntegration(root: home.root, clock: FakeClock()).install()

        #expect(try environment(home) == [["name": "CLAUDE_CONFIG_DIR", "value": profile.path]])
    }

    @Test func aConfigDirTheUserSetIsRefusedWithoutWriting() throws {
        let home = try TempHome()
        let original = "{\"\(key)\": [{\"name\": \"CLAUDE_CONFIG_DIR\", \"value\": \"/Users/me/claude\"}]}"
        let file = try home.write(original, to: settingsPath)
        try Pointer(root: home.root).write(configDir: try home.folder("profiles/acc-1/home"))
        let vscode = VSCodeEnvIntegration(root: home.root, clock: FakeClock())

        #expect(throws: IntegrationError.userOwned(path: file.path)) { try vscode.install() }
        #expect(try home.text(settingsPath) == original)
        #expect(vscode.status() == .notInstalled)
    }

    @Test func aKeyThatIsNotAnArrayOfObjectsIsRefused() throws {
        let home = try TempHome()
        let file = try home.write("{\"\(key)\": {\"CLAUDE_CONFIG_DIR\": \"/x\"}}", to: settingsPath)
        let vscode = VSCodeEnvIntegration(root: home.root, clock: FakeClock())

        #expect(throws: IntegrationError.userOwned(path: file.path)) { try vscode.install() }
    }

    @Test func settingsWithCommentsAreRefusedWithoutWriting() throws {
        let home = try TempHome()
        let original = "{\n  // my font\n  \"editor.fontSize\": 13\n}\n"
        let file = try home.write(original, to: settingsPath)
        try Pointer(root: home.root).write(configDir: try home.folder("profiles/acc-1/home"))
        let vscode = VSCodeEnvIntegration(root: home.root, clock: FakeClock())

        #expect(throws: IntegrationError.unsupportedFile(path: file.path)) { try vscode.install() }
        #expect(try home.text(settingsPath) == original)
    }

    @Test func anInvalidPointerIsRefused() throws {
        let home = try TempHome()
        try home.write("relative/path", to: ".switchboard/active-claude-config-dir")
        let vscode = VSCodeEnvIntegration(root: home.root, clock: FakeClock())

        #expect(throws: IntegrationError.invalidPointer) { try vscode.install() }
        #expect(!home.exists(settingsPath))
    }
}
