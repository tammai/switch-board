import Foundation
import Testing
@testable import SwitchboardShared

private let begin = "# >>> switchboard >>>"

@Suite struct ShellHookInstallTests {
    @Test func installAddsOneBlockPerShellAndUninstallRestoresEveryFileByteForByte() throws {
        let home = try TempHome()
        let zshrc = "export EDITOR=vim\n"
        let bashrc = "alias ll='ls -l'"
        try home.write(zshrc, to: ".zshrc")
        try home.write(bashrc, to: ".bashrc")
        _ = try home.folder(".config/fish")
        let shell = ShellHookIntegration(root: home.root, clock: FakeClock())

        try shell.install()

        for rcFile in [".zshrc", ".bashrc"] {
            let text = try home.text(rcFile)
            #expect(occurrences(of: begin, in: text) == 1)
            #expect(text.contains("$HOME/.switchboard/shell/claude.sh"))
        }
        let fish = try home.text(".config/fish/conf.d/switchboard.fish")
        #expect(occurrences(of: begin, in: fish) == 1)
        #expect(fish.contains("$HOME/.switchboard/shell/claude.fish"))
        #expect(!home.exists(".bash_profile"))
        #expect(home.exists(".switchboard/shell/claude.sh"))
        #expect(home.exists(".switchboard/shell/claude.fish"))

        try shell.uninstall()

        #expect(try home.text(".zshrc") == zshrc)
        #expect(try home.text(".bashrc") == bashrc)
        #expect(!home.exists(".config/fish/conf.d/switchboard.fish"))
        #expect(!home.exists(".switchboard/shell/claude.sh"))
        #expect(!home.exists(".switchboard/shell/claude.fish"))
    }

    @Test func aMissingZshrcIsCreatedAndRemovedAgain() throws {
        let home = try TempHome()
        let shell = ShellHookIntegration(root: home.root, clock: FakeClock())

        try shell.install()
        #expect(occurrences(of: begin, in: try home.text(".zshrc")) == 1)
        #expect(!home.exists(".bashrc"))
        #expect(!home.exists(".config/fish/conf.d/switchboard.fish"))

        try shell.uninstall()
        #expect(!home.exists(".zshrc"))
    }

    @Test func bashProfileGetsTheBlockWhenItExists() throws {
        let home = try TempHome()
        try home.write("[ -f ~/.bashrc ] && . ~/.bashrc\n", to: ".bash_profile")
        let shell = ShellHookIntegration(root: home.root, clock: FakeClock())

        try shell.install()
        #expect(occurrences(of: begin, in: try home.text(".bash_profile")) == 1)
        try shell.uninstall()
        #expect(try home.text(".bash_profile") == "[ -f ~/.bashrc ] && . ~/.bashrc\n")
    }

    @Test func installingTwiceKeepsOneBlock() throws {
        let home = try TempHome()
        let shell = ShellHookIntegration(root: home.root, clock: FakeClock())

        try shell.install()
        try shell.install()
        #expect(occurrences(of: begin, in: try home.text(".zshrc")) == 1)
        try shell.uninstall()
        #expect(!home.exists(".zshrc"))
    }

    @Test func aSymlinkedRcIsEditedAtItsTargetAndTheLinkStays() throws {
        let home = try TempHome()
        let target = try home.write("# dotfiles\n", to: "dotfiles/zshrc")
        try FileManager.default.createSymbolicLink(at: home.url.appendingPathComponent(".zshrc"),
                                                   withDestinationURL: target)
        let shell = ShellHookIntegration(root: home.root, clock: FakeClock())

        try shell.install()
        #expect(occurrences(of: begin, in: try home.text("dotfiles/zshrc")) == 1)
        try shell.uninstall()

        #expect(try home.text("dotfiles/zshrc") == "# dotfiles\n")
        let link = try FileManager.default.destinationOfSymbolicLink(
            atPath: home.url.appendingPathComponent(".zshrc").path)
        #expect(link == target.path)
    }
}
