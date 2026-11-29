import Foundation
import Testing
@testable import SwitchboardShared

private func bytes(_ url: URL) throws -> Data { try Data(contentsOf: url) }
private func text(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

private func makeFS(_ home: TempHome) -> SafeFS { SafeFS(root: home.root, clock: FakeClock()) }

@Suite struct SafeFSBlockTests {
    @Test(arguments: ["export A=1\n", "export A=1", "", "line1\n\nline3\n\n"])
    func installReinstallUninstallRestoresTheFileByteForByte(original: String) throws {
        let home = try TempHome()
        let rcFile = try home.write(original, to: ".zshrc")
        let safeFS = makeFS(home)

        let backup = try safeFS.installBlock("claude() { echo v1; }", in: rcFile, previousBody: nil)
        let installed = try text(rcFile)
        #expect(installed.hasPrefix(original))
        #expect(installed.contains("# >>> switchboard >>>\nclaude() { echo v1; }\n# <<< switchboard <<<"))
        #expect(try safeFS.blockBody(in: rcFile) == "claude() { echo v1; }")

        _ = try safeFS.installBlock("claude() { echo v2; }", in: rcFile, previousBody: "claude() { echo v1; }")
        #expect(try safeFS.blockBody(in: rcFile) == "claude() { echo v2; }")
        #expect(try text(rcFile).components(separatedBy: "# >>> switchboard >>>").count == 2)

        _ = try safeFS.uninstallBlock(in: rcFile, expectedBody: "claude() { echo v2; }", installBackup: backup)
        #expect(try bytes(rcFile) == Data(original.utf8))
    }

    @Test func blockLayoutFollowsTheContract() throws {
        let home = try TempHome()
        let withNewline = try home.write("a\n", to: "one")
        let withoutNewline = try home.write("a", to: "two")
        let safeFS = makeFS(home)
        _ = try safeFS.installBlock("body", in: withNewline, previousBody: nil)
        _ = try safeFS.installBlock("body", in: withoutNewline, previousBody: nil)
        #expect(try text(withNewline) == "a\n# >>> switchboard >>>\nbody\n# <<< switchboard <<<\n")
        #expect(try text(withoutNewline) == "a\n# >>> switchboard >>>\nbody\n# <<< switchboard <<<")
    }

    @Test func aFileThatDidNotExistIsRemovedAgainOnUninstall() throws {
        let home = try TempHome()
        let rcFile = home.url.appendingPathComponent(".config/fish/conf.d/switchboard.fish")
        let safeFS = makeFS(home)

        let backup = try safeFS.installBlock("function claude; end", in: rcFile, previousBody: nil)
        #expect(FileManager.default.fileExists(atPath: rcFile.path))

        _ = try safeFS.uninstallBlock(in: rcFile, expectedBody: "function claude; end", installBackup: backup)
        #expect(!FileManager.default.fileExists(atPath: rcFile.path))
    }

    @Test func userLinesAddedAfterTheBlockSurviveUninstall() throws {
        let home = try TempHome()
        let rcFile = try home.write("export A=1\n", to: ".bashrc")
        let safeFS = makeFS(home)
        let backup = try safeFS.installBlock("body", in: rcFile, previousBody: nil)
        try Data((try text(rcFile) + "export B=2\n").utf8).write(to: rcFile)

        _ = try safeFS.uninstallBlock(in: rcFile, expectedBody: "body", installBackup: backup)
        #expect(try text(rcFile) == "export A=1\nexport B=2\n")
    }
}

@Suite struct SafeFSHandEditTests {
    @Test func installRefusesAHandEditedBlockAndLeavesTheFileUnchanged() throws {
        let home = try TempHome()
        let rcFile = try home.write("export A=1\n", to: ".zshrc")
        let safeFS = makeFS(home)
        _ = try safeFS.installBlock("ours", in: rcFile, previousBody: nil)
        let edited = try text(rcFile).replacingOccurrences(of: "ours", with: "ours\nalias x=y")
        try Data(edited.utf8).write(to: rcFile)

        #expect(throws: SafeFSError.blockEditedByHand(found: "ours\nalias x=y", expected: "ours")) {
            try safeFS.installBlock("ours v2", in: rcFile, previousBody: "ours")
        }
        #expect(try text(rcFile) == edited)
    }

    @Test func uninstallRefusesAHandEditedBlockAndLeavesTheFileUnchanged() throws {
        let home = try TempHome()
        let rcFile = try home.write("export A=1\n", to: ".zshrc")
        let safeFS = makeFS(home)
        let backup = try safeFS.installBlock("ours", in: rcFile, previousBody: nil)
        let edited = try text(rcFile).replacingOccurrences(of: "ours", with: "mine")
        try Data(edited.utf8).write(to: rcFile)

        #expect(throws: SafeFSError.blockEditedByHand(found: "mine", expected: "ours")) {
            try safeFS.uninstallBlock(in: rcFile, expectedBody: "ours", installBackup: backup)
        }
        #expect(try text(rcFile) == edited)
    }

    @Test func installRefusesWhenABlockExistsButNoPreviousBodyIsKnown() throws {
        let home = try TempHome()
        let rcFile = try home.write("# >>> switchboard >>>\nsomeone's\n# <<< switchboard <<<\n", to: ".zshrc")
        let before = try text(rcFile)
        #expect(throws: SafeFSError.blockEditedByHand(found: "someone's", expected: nil)) {
            try makeFS(home).installBlock("ours", in: rcFile, previousBody: nil)
        }
        #expect(try text(rcFile) == before)
    }

    @Test(arguments: [
        "# >>> switchboard >>>\nno end\n",
        "# >>> switchboard >>>\na\n# <<< switchboard <<<\n# >>> switchboard >>>\nb\n# <<< switchboard <<<\n",
        "# <<< switchboard <<<\n# >>> switchboard >>>\n"
    ])
    func malformedMarkersAreRefused(content: String) throws {
        let home = try TempHome()
        let rcFile = try home.write(content, to: ".zshrc")
        let safeFS = makeFS(home)
        #expect(throws: SafeFSError.malformedBlock) { try safeFS.installBlock("ours", in: rcFile, previousBody: "a") }
        #expect(throws: SafeFSError.malformedBlock) {
            try safeFS.uninstallBlock(in: rcFile, expectedBody: "a", installBackup: nil)
        }
        #expect(try text(rcFile) == content)
    }
}
