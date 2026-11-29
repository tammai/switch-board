import Foundation
import Testing
@testable import SwitchboardShared

// Contract K4.2 for the app's terminal step: the profile path goes in as quoted data, never as code.
@Suite struct SignInStepsTests {
    @Test func thePathIsSingleQuotedForEveryShell() {
        let command = TerminalSignInSteps.command(configDir: "/Users/x/Library/Application Support/It's/home")
        #expect(command == #"env CLAUDE_CONFIG_DIR='/Users/x/Library/Application Support/It'\''s/home' claude"#)
    }

    @Test func pathsNoQuotingMakesSafeAreRefused() {
        #expect(TerminalSignInSteps.command(configDir: "relative/home") == nil)
        #expect(TerminalSignInSteps.command(configDir: "/a\\b") == nil)
        #expect(TerminalSignInSteps.command(configDir: "/a\nb") == nil)
    }

    @Test func aRefusedPathOpensNoTerminal() async {
        let terminals = FakeTerminals()
        let steps = TerminalSignInSteps(terminals: terminals)

        await #expect(throws: TerminalSignInSteps.Failure.unsafePath) {
            try await steps.openSignInTerminal(configDir: URL(fileURLWithPath: "/a\\b"))
        }
        #expect(terminals.calls.isEmpty)
    }

    @Test func aSafePathOpensOneWindow() async throws {
        let terminals = FakeTerminals()
        try await TerminalSignInSteps(terminals: terminals).openSignInTerminal(configDir: URL(fileURLWithPath: "/p/h"))
        #expect(terminals.calls == [.openWindow("env CLAUDE_CONFIG_DIR='/p/h' claude")])
    }
}
