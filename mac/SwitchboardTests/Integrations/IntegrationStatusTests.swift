import Foundation
import Testing
@testable import SwitchboardShared

private let vscodePath = "Library/Application Support/Code/User/settings.json"

@Suite struct IntegrationStatusTests {
    @Test func nothingIsInstalledInAFreshHome() throws {
        let home = try TempHome()
        let all: [any OptInIntegration] = [
            ShellHookIntegration(root: home.root, clock: FakeClock()),
            VSCodeEnvIntegration(root: home.root, clock: FakeClock()),
            StatusLineFeedIntegration(root: home.root, clock: FakeClock()),
            SessionHooksIntegration(root: home.root, clock: FakeClock())
        ]

        #expect(all.map(\.name) == [.shell, .vscode, .statusline, .hooks])
        for integration in all {
            #expect(integration.status() == .notInstalled)
            #expect(throws: IntegrationError.notInstalled) { try integration.uninstall() }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.url.path).isEmpty)
    }

    @Test func aBlockEditedByHandNeedsAttentionAndIsNotUninstalled() throws {
        let home = try TempHome()
        let shell = ShellHookIntegration(root: home.root, clock: FakeClock())
        try shell.install()
        #expect(shell.status() == .installed)
        let zshrc = home.url.appendingPathComponent(".zshrc")
        let edited = try home.text(".zshrc").replacingOccurrences(of: "# <<< switchboard <<<",
                                                                 with: "export MINE=1\n# <<< switchboard <<<")
        try home.write(edited, to: ".zshrc")

        guard case .needsAttention = shell.status() else {
            Issue.record("expected needsAttention, got \(shell.status())")
            return
        }
        #expect(throws: IntegrationError.editedByHand(path: zshrc.path)) { try shell.uninstall() }
        #expect(try home.text(".zshrc") == edited)
    }

    @Test func aVSCodeValueEditedByHandNeedsAttentionAndIsNotUninstalled() throws {
        let home = try TempHome()
        let file = try home.write("{}", to: vscodePath)
        let profile = try home.folder("profiles/acc-1/home")
        try Pointer(root: home.root).write(configDir: profile)
        let vscode = VSCodeEnvIntegration(root: home.root, clock: FakeClock())
        try vscode.install()
        let edited = try home.text(vscodePath).replacingOccurrences(of: profile.path, with: "/Users/me/other")
        try home.write(edited, to: vscodePath)

        guard case .needsAttention = vscode.status() else {
            Issue.record("expected needsAttention, got \(vscode.status())")
            return
        }
        #expect(throws: IntegrationError.editedByHand(path: file.path)) { try vscode.uninstall() }
        #expect(throws: IntegrationError.editedByHand(path: file.path)) { try vscode.apply(.systemDefault) }
        #expect(try home.text(vscodePath) == edited)
    }

    @Test func aRemovedBlockNeedsAttention() throws {
        let home = try TempHome()
        try home.write("# mine\n", to: ".zshrc")
        let shell = ShellHookIntegration(root: home.root, clock: FakeClock())
        try shell.install()
        try home.write("# mine\n", to: ".zshrc")

        guard case .needsAttention = shell.status() else {
            Issue.record("expected needsAttention, got \(shell.status())")
            return
        }
        try shell.uninstall()
        #expect(try home.text(".zshrc") == "# mine\n")
        #expect(shell.status() == .notInstalled)
    }

    @Test func anInterruptedInstallIsFinishedByUninstall() throws {
        let home = try TempHome()
        try home.write("# zsh\n", to: ".zshrc")
        try home.write("# bash\n", to: ".bashrc")
        let shell = ShellHookIntegration(root: home.root, clock: FakeClock())
        try shell.install()
        // As if the app died after editing .zshrc, before .bashrc and before marking the install finished.
        let safeFS = SafeFS(root: home.root, clock: FakeClock())
        let body = try #require(try safeFS.blockBody(in: home.url.appendingPathComponent(".bashrc")))
        try safeFS.uninstallBlock(in: home.url.appendingPathComponent(".bashrc"), expectedBody: body,
                                  installBackup: nil)
        let record = home.root.appSupportDir.appendingPathComponent("integrations/shell.json")
        let text = try String(contentsOf: record, encoding: .utf8)
        try Data(text.replacingOccurrences(of: "\"installed\"", with: "\"installing\"").utf8).write(to: record)

        guard case .needsAttention = shell.status() else {
            Issue.record("expected needsAttention, got \(shell.status())")
            return
        }
        try shell.uninstall()

        #expect(try home.text(".zshrc") == "# zsh\n")
        #expect(try home.text(".bashrc") == "# bash\n")
        #expect(shell.status() == .notInstalled)
    }
}
