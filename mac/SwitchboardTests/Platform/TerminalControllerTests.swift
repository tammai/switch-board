import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct SessionFocusTests {
    private let terminals = FakeTerminals()

    private func focus(_ session: RunningSession) async -> ControlResult {
        let clock = FakeClock()
        let actions = SessionActions(sessions: SessionList([session]).provider,
                                     signaller: FakeSignaller(clock: clock), terminals: terminals, clock: clock)
        return await actions.focus(session)
    }

    @Test func terminalAndITermSessionsAreFocusedByTty() async {
        #expect(await focus(makeSession(place: .terminal, tty: "ttys003")) == .done)
        #expect(await focus(makeSession(place: .iterm, tty: "ttys004")) == .done)

        #expect(terminals.calls == [.focus(.tab(TerminalTab(app: .terminal, tty: "ttys003"))),
                                    .focus(.tab(TerminalTab(app: .iterm, tty: "ttys004")))])
    }

    @Test func vsCodeIsFocusedByFolderAndOrcaByApp() async {
        #expect(await focus(makeSession(place: .vscode, cwd: "/code/app")) == .done)
        #expect(await focus(makeSession(place: .orca)) == .done)

        #expect(terminals.calls == [.focus(.vscode(folder: "/code/app")), .focus(.orca)])
    }

    @Test(arguments: [makeSession(place: .other), makeSession(place: .unknown), makeSession(place: .vscode, cwd: nil),
                      makeSession(place: .terminal, tty: nil)])
    func placesThatCantBeFocusedAreRefused(session: RunningSession) async {
        #expect(await focus(session) == .refused)
        #expect(terminals.calls.isEmpty)
    }
}

@Suite struct AppleScriptTerminalTests {
    private let runner = FakeProcessRunner()
    private let osascript = "/usr/bin/osascript"

    private var controller: AppleScriptTerminalController { AppleScriptTerminalController(runner: runner) }

    private func answer(_ arguments: [String], _ stdout: String, exit: Int32 = 0) {
        runner.respond(to: osascript, arguments, with: ProcessResult(exitCode: exit, stdout: Data(stdout.utf8),
                                                                    stderr: Data()))
    }

    @Test func focusingATerminalTabPassesTheTtyAsAnArgument() async throws {
        let tab = TerminalTab(app: .terminal, tty: "ttys003")
        answer(AppleScriptTerminalController.arguments(.focus, tab.app, ["/dev/ttys003"]), "ok\n")

        #expect(await controller.focus(.tab(tab)) == .done)
        let call = try #require(runner.recordedCalls.first)
        #expect(call.executable == osascript)
        #expect(call.arguments.last == "/dev/ttys003")
        #expect(call.arguments.dropLast().allSatisfy { !$0.contains("ttys003") })
    }

    @Test func typingIntoAnITermTabPassesTheCommandUnchanged() async throws {
        let command = #"cd '/code/a "b" \c' && env CLAUDE_CONFIG_DIR='/p' claude --resume 's1'"#
        let tab = TerminalTab(app: .iterm, tty: "ttys011")
        answer(AppleScriptTerminalController.arguments(.type, tab.app, ["/dev/ttys011", command]), "ok")

        #expect(await controller.type(command, into: tab) == .done)
        let call = try #require(runner.recordedCalls.first)
        #expect(Array(call.arguments.suffix(2)) == ["/dev/ttys011", command])
        #expect(call.arguments.dropLast(2).allSatisfy { !$0.contains("claude") })
    }

    @Test func aTabThatIsGoneOrAFailingScriptIsReported() async {
        let tab = TerminalTab(app: .terminal, tty: "ttys003")
        answer(AppleScriptTerminalController.arguments(.focus, tab.app, ["/dev/ttys003"]), "missing\n")
        #expect(await controller.focus(.tab(tab)) == .notFound)

        answer(AppleScriptTerminalController.arguments(.focus, tab.app, ["/dev/ttys003"]), "", exit: 1)
        #expect(await controller.focus(.tab(tab)) == .failed)
    }

    @Test func aNewWindowRunsTheCommandInTerminal() async throws {
        answer(AppleScriptTerminalController.arguments(.openWindow, .terminal, ["claude --resume 's1'"]), "ok")

        #expect(await controller.openWindow(running: "claude --resume 's1'") == .done)
        #expect(runner.recordedCalls.first?.arguments.last == "claude --resume 's1'")
    }

    @Test(arguments: ["ttys003\" & do shell script \"x", "../ttys003", "", "console", "ttys"])
    func aMalformedTtyIsRefusedWithoutRunningAnything(tty: String) async {
        let tab = TerminalTab(app: .terminal, tty: tty)
        #expect(await controller.focus(.tab(tab)) == .refused)
        #expect(await controller.type("claude", into: tab) == .refused)
        #expect(runner.recordedCalls.isEmpty)
    }

    @Test(arguments: ["claude\nrm -rf ~", "claude\r", "claude\u{1b}[A", "claude\u{7f}"])
    func aCommandWithAControlCharacterIsRefused(command: String) async {
        #expect(await controller.type(command, into: TerminalTab(app: .terminal, tty: "ttys003")) == .refused)
        #expect(await controller.openWindow(running: command) == .refused)
        #expect(runner.recordedCalls.isEmpty)
    }

    @Test func vsCodeOpensTheFolderAndOrcaIsBroughtForward() async {
        runner.respond(to: "/usr/bin/open", ["-a", "Visual Studio Code", "/code/app"],
                       with: ProcessResult(exitCode: 0, stdout: Data(), stderr: Data()))
        runner.respond(to: "/usr/bin/open", ["-a", "Orca"],
                       with: ProcessResult(exitCode: 0, stdout: Data(), stderr: Data()))

        #expect(await controller.focus(.vscode(folder: "/code/app")) == .done)
        #expect(await controller.focus(.orca) == .done)
        #expect(runner.recordedCalls.map(\.executable) == ["/usr/bin/open", "/usr/bin/open"])
    }

    @Test(arguments: ["code/app", "-a", "/code/a\nb"])
    func aFolderThatIsNotOneAbsolutePathIsRefused(folder: String) async {
        #expect(await controller.focus(.vscode(folder: folder)) == .refused)
        #expect(runner.recordedCalls.isEmpty)
    }
}
