import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct ResumeCommandTests {
    @Test func theCommandUsesTheSessionsOwnAccountAndFolder() {
        let session = makeSession(configDir: .path("/Users/me/Library/Application Support/Switchboard/p/home"))

        #expect(SessionActions.resumeCommand(for: session)
            == "cd '/code/app' && env CLAUDE_CONFIG_DIR='/Users/me/Library/Application Support/Switchboard/p/home' "
            + "claude --resume 's1'")
    }

    @Test func systemDefaultUnsetsTheVariable() {
        #expect(SessionActions.resumeCommand(for: makeSession(configDir: .systemDefault))
            == "cd '/code/app' && env -u CLAUDE_CONFIG_DIR claude --resume 's1'")
    }

    @Test func singleQuotesInPathsAreEscapedForTheShell() {
        let session = makeSession(configDir: .path("/p/it's"), cwd: "/code/'quoted' $HOME `x`")

        #expect(SessionActions.resumeCommand(for: session)
            == #"cd '/code/'\''quoted'\'' $HOME `x`' && env CLAUDE_CONFIG_DIR='/p/it'\''s' claude --resume 's1'"#)
    }

    @Test func theQuotedCommandReachesTheShellAsData() async throws {
        let session = makeSession(configDir: .path("/p/it's $(echo hi)"), cwd: "/")
        let command = try #require(SessionActions.resumeCommand(for: session))
        let probe = command.replacingOccurrences(of: "env CLAUDE_CONFIG_DIR=", with: "printf %s ")
            .replacingOccurrences(of: " claude --resume 's1'", with: "")
        let result = try await SystemProcessRunner().run(URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", probe],
                                                         environment: ["PATH": "/usr/bin:/bin"])

        #expect(result.stdoutText == "/p/it's $(echo hi)")
    }

    @Test func withoutAFolderThereIsNoCdPart() {
        #expect(SessionActions.resumeCommand(for: makeSession(cwd: nil))
            == "env CLAUDE_CONFIG_DIR='/profiles/a' claude --resume 's1'")
    }

    @Test(arguments: [makeSession("pid-501"), makeSession(configDir: .unknown),
                      makeSession(cwd: "/code/a\nrm -rf ~"), makeSession(configDir: .path("/p/\r")),
                      makeSession(configDir: .path("/p/\u{1b}"))])
    func noCommandForAScanOnlyRowAnUnknownAccountOrAControlCharacter(session: RunningSession) {
        #expect(SessionActions.resumeCommand(for: session) == nil)
    }
}
