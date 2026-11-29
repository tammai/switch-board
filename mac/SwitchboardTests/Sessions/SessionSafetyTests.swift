import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct UnsafeCommandValueTests {
    @Test(arguments: ["/code/x\\'; open -a Calculator; #", "/code/a\\b", "/code/\u{202E}gnp.exe", "/code/a\u{2028}b",
                      "/code/a\u{200B}b", "/code/a\u{2029}b"])
    func aFolderFishOrADisplayCouldMisreadIsRefused(folder: String) {
        #expect(SessionActions.resumeCommand(for: makeSession(cwd: folder)) == nil)
        #expect(SessionActions.resumeCommand(for: makeSession(configDir: .path(folder))) == nil)
    }

    @Test func aSessionIdThatLooksLikeAnOptionIsRefused() {
        var session = makeSession()
        session.sessionId = "--dangerously-skip-permissions"
        #expect(SessionActions.resumeCommand(for: session) == nil)
    }

    @Test func aRestartWithABackslashInTheFolderSignalsNothing() async {
        let clock = FakeClock()
        let signaller = FakeSignaller(clock: clock)
        signaller.add(501)
        let terminals = FakeTerminals()
        let restarter = SessionRestarter(sessions: SessionList([makeSession(pid: 501, cwd: "/code/a\\'b")]).provider,
                                         signaller: signaller, terminals: terminals, clock: clock, root: testRoot)
        let result = await restarter.handle(restartSwitch())

        #expect(result == .report(SessionSwitchReport(outcomes: ["s1": .unsafeCommand], reloadVSCode: false)))
        #expect(signaller.sent.isEmpty)
        #expect(terminals.calls.isEmpty)
    }
}

@Suite struct PlaceAllowlistTests {
    private func place(_ scan: [ScannedProcess], pid: Int32 = 501) async throws -> RunningSession {
        let home = try TempHome()
        try writeSessionFile(home, hookFields(id: "s1", pid: Int(pid), tty: nil))
        let rows = await SessionRegistry(root: home.root, scanner: FakeScanner(scan), clock: FakeClock(),
                                         profiles: { [] }).refresh()
        return try #require(rows.first { $0.id == "s1" })
    }

    private func chain(_ links: [(String, String?)]) -> [ScannedProcess] {
        var processes = [ScannedProcess(pid: 1, ppid: 0, tty: nil, executable: "/sbin/launchd")]
        for (index, link) in links.enumerated() {
            processes.append(ScannedProcess(pid: Int32(index + 10), ppid: index == 0 ? 1 : Int32(index + 9),
                                            tty: link.1, executable: link.0))
        }
        processes.append(ScannedProcess(pid: 501, ppid: Int32(links.count + 9), tty: links.last?.1 ?? nil,
                                        executable: claudeExecutable))
        return processes
    }

    @Test(arguments: ["/Applications/Visual Studio Code - Insiders.app/Contents/MacOS/Electron",
                      "/Applications/Cursor.app/Contents/Frameworks/Cursor Helper (Plugin).app/Contents/MacOS/x",
                      "/Applications/Windsurf.app/Contents/MacOS/Electron",
                      "/Applications/VSCodium.app/Contents/MacOS/Electron"])
    func editorsBuiltOnVSCodeAreVSCode(app: String) async throws {
        #expect(try await place(chain([(app, nil)])).place == .vscode)
    }

    @Test func aClaudeWithoutATtyUnderAnUnknownAppIsLeftAlone() async throws {
        #expect(try await place(chain([("/Applications/Unknown.app/Contents/MacOS/Unknown", nil)])).place == .unknown)
    }

    @Test(arguments: ["/opt/homebrew/bin/tmux", "/usr/bin/screen", "/opt/homebrew/bin/zellij"])
    func aClaudeInsideAMultiplexerIsLeftAlone(server: String) async throws {
        #expect(try await place(chain([(server, nil), ("-zsh", "ttys009")])).place == .unknown)
    }

    @Test func aClaudeInAPtyNestedInsideATabIsLeftAlone() async throws {
        let nested = chain([(terminalApp, nil), ("-zsh", "ttys003"), ("/opt/homebrew/bin/nvim", "ttys003"),
                            ("/bin/zsh", "ttys009")])
        #expect(try await place(nested).place == .unknown)
    }

    @Test func aClaudeStartedFromAnEditorIsLeftAlone() async throws {
        let underVim = chain([(terminalApp, nil), ("-zsh", "ttys003"), ("/usr/bin/vim", "ttys003"),
                              ("/bin/sh", "ttys003")])
        #expect(try await place(underVim).place == .unknown)
    }

    @Test func shellsAndLoginBetweenTheTabAndClaudeAreFine() async throws {
        let shells = chain([(terminalApp, nil), ("/usr/bin/login", "ttys003"), ("-zsh", "ttys003"),
                            ("/bin/bash", "ttys003")])
        #expect(try await place(shells).place == .terminal)
    }

    @Test func aStopOrRestartNeverReachesAnUnknownPlace() async {
        let clock = FakeClock()
        let signaller = FakeSignaller(clock: clock)
        signaller.add(501)
        let list = SessionList([makeSession(pid: 501, place: .unknown)])
        let actions = SessionActions(sessions: list.provider, signaller: signaller, terminals: FakeTerminals(),
                                     clock: clock)
        #expect(await actions.stop(id: "s1", confirmed: true) == .notTouched(.unknownPlace))
        #expect(signaller.sent.isEmpty)
    }
}

@Suite struct SystemDefaultTargetTests {
    private let clock = FakeClock()

    @Test func theClaudeFolderAsATargetIsSystemDefault() async {
        let signaller = FakeSignaller(clock: clock)
        signaller.add(501)
        signaller.add(502)
        let terminals = FakeTerminals()
        let list = SessionList([makeSession("sys", pid: 501, configDir: .systemDefault),
                                makeSession("s1", pid: 502)])
        let restarter = SessionRestarter(sessions: list.provider, signaller: signaller, terminals: terminals,
                                         clock: clock, root: testRoot)
        let target = SessionTarget(configDir: testRoot.claudeDefaultDir.path + "/")

        let result = await restarter.handle(restartSwitch(target))

        guard case let .report(report) = result else { Issue.record("no report"); return }
        #expect(report.outcomes["sys"] == .alreadyOnTarget)
        #expect(report.outcomes["s1"] == .restarted)
        #expect(terminals.calls == [.type("cd '/code/app' && env -u CLAUDE_CONFIG_DIR claude --resume 's1'",
                                          TerminalTab(app: .terminal, tty: "ttys003"))])
    }
}

@Suite struct RelaunchCheckedFirstTests {
    private let clock = FakeClock()
    private let signaller: FakeSignaller
    private let terminals = FakeTerminals()

    init() { signaller = FakeSignaller(clock: clock) }

    private func restart(_ session: RunningSession, prepare: ControlResult) async -> RestartOutcome? {
        signaller.add(501)
        terminals.prepareResult.mutate { $0 = prepare }
        let restarter = SessionRestarter(sessions: SessionList([session]).provider, signaller: signaller,
                                         terminals: terminals, clock: clock, root: testRoot)
        guard case let .report(report) = await restarter.handle(restartSwitch()) else { return nil }
        return report.outcomes["s1"]
    }

    @Test(arguments: [ControlResult.notFound, .failed, .refused])
    func aTabThatCantBeScriptedIsFoundOutBeforeTheSignal(prepare: ControlResult) async {
        let outcome = await restart(makeSession(pid: 501), prepare: prepare)

        #expect(outcome == .cantRelaunch)
        #expect(signaller.sent.isEmpty)
        #expect(terminals.prepared.value == [.tab(TerminalTab(app: .terminal, tty: "ttys003"))])
        #expect(terminals.calls.isEmpty)
    }

    @Test func aNewWindowIsCheckedFirstToo() async {
        let outcome = await restart(makeSession(pid: 501, place: .other), prepare: .failed)

        #expect(outcome == .cantRelaunch)
        #expect(signaller.sent.isEmpty)
        #expect(terminals.prepared.value == [.newWindow])
    }

    @Test func aSessionThatTurnsBusyDuringTheCheckIsNotSignalledWhileBusy() async {
        signaller.add(501)
        let list = SessionList([makeSession(pid: 501)])
        list.beforeEach.mutate { hook in
            hook = { call in list.update("s1") { $0.state = call == 3 ? .working : .idle } }
        }
        let restarter = SessionRestarter(sessions: list.provider, signaller: signaller, terminals: terminals,
                                         clock: clock, root: testRoot)

        let result = await restarter.handle(restartSwitch())

        #expect(result == .report(SessionSwitchReport(outcomes: ["s1": .restarted], reloadVSCode: false)))
        #expect(signaller.sent.count == 1)
        #expect(list.calls.value >= 5)
        #expect(terminals.prepared.value.count == 2)
    }

    @Test(arguments: [NotTouchedReason.agentTeam, .unknownPlace, .orca])
    func aSessionThatBecomesOffLimitsDuringTheCheckIsNeverSignalled(reason: NotTouchedReason) async {
        signaller.add(501)
        let list = SessionList([makeSession(pid: 501)])
        list.beforeEach.mutate { hook in
            hook = { call in
                guard call == 3 else { return }
                list.update("s1") { session in
                    switch reason {
                    case .agentTeam: session.agentTeam = true
                    case .orca: session.place = .orca
                    default: session.place = .unknown
                    }
                }
            }
        }
        let restarter = SessionRestarter(sessions: list.provider, signaller: signaller, terminals: terminals,
                                         clock: clock, root: testRoot)

        let result = await restarter.handle(restartSwitch())

        #expect(result == .report(SessionSwitchReport(outcomes: ["s1": .notTouched(reason)], reloadVSCode: false)))
        #expect(signaller.sent.isEmpty)
        #expect(terminals.calls.isEmpty)
    }

    @Test func theAppleScriptCheckFindsTheTabWithoutFocusingOrTyping() async throws {
        let runner = FakeProcessRunner()
        let controller = AppleScriptTerminalController(runner: runner)
        runner.respond(to: "/usr/bin/osascript",
                       AppleScriptTerminalController.arguments(.find, .iterm, ["/dev/ttys004"]),
                       with: ProcessResult(exitCode: 0, stdout: Data("missing\n".utf8), stderr: Data()))

        #expect(await controller.prepare(.tab(TerminalTab(app: .iterm, tty: "ttys004"))) == .notFound)
        let script = try #require(runner.recordedCalls.first).arguments.joined(separator: "\n")
        #expect(!script.contains("select") && !script.contains("write text") && !script.contains("activate"))
        #expect(await controller.prepare(.tab(TerminalTab(app: .iterm, tty: "console"))) == .refused)
    }

    @Test func theAppleScriptCheckForANewWindowOnlyAsksTerminal() async throws {
        let runner = FakeProcessRunner()
        runner.respond(to: "/usr/bin/osascript", AppleScriptTerminalController.arguments(.checkWindow, .terminal, []),
                       with: ProcessResult(exitCode: 0, stdout: Data("ok".utf8), stderr: Data()))

        #expect(await AppleScriptTerminalController(runner: runner).prepare(.newWindow) == .done)
        let script = try #require(runner.recordedCalls.first).arguments.joined(separator: "\n")
        #expect(!script.contains("do script") && !script.contains("activate"))
    }
}

@Suite struct JobRulesTests {
    private let clock = FakeClock()
    private let signaller: FakeSignaller
    private let terminals = FakeTerminals()

    init() { signaller = FakeSignaller(clock: clock) }

    @Test func aMoveUnderWayIsNotRetargetedByALaterSwitch() async {
        signaller.add(501)
        let list = SessionList([makeSession(pid: 501, state: .working)])
        let restarter = SessionRestarter(sessions: list.provider, signaller: signaller, terminals: terminals,
                                         clock: clock, root: testRoot)
        let landed: LockedBox<Task<SwitchSessionsResult, Never>?> = LockedBox(nil)
        list.beforeEach.mutate { hook in
            hook = { call in
                guard call == 3 else { return }
                landed.mutate { $0 = Task { await restarter.handle(restartSwitch()) } }
                _ = await eventually { await restarter.jobJoins(for: "s1") == 1 }
                list.update("s1") { $0.state = .idle }
            }
        }

        let outcome = await restarter.move(sessionId: "s1", to: SessionTarget(configDir: "/profiles/c"), maxWait: 120)
        _ = await landed.value?.value

        #expect(outcome == .restarted)
        #expect(signaller.sent.count == 1)
        #expect(terminals.calls == [.type("cd '/code/app' && env CLAUDE_CONFIG_DIR='/profiles/c' claude --resume 's1'",
                                          TerminalTab(app: .terminal, tty: "ttys003"))])
    }

    @Test func aKeepSwitchLeavesARestartUnderWayAloneAndDoesNotReportIt() async {
        signaller.add(501)
        let list = SessionList([makeSession(pid: 501, state: .working)])
        let restarter = SessionRestarter(sessions: list.provider, signaller: signaller, terminals: terminals,
                                         clock: clock, root: testRoot)
        let keepReport: LockedBox<SwitchSessionsResult?> = LockedBox(nil)
        list.beforeEach.mutate { hook in
            hook = { call in
                guard call == 3 else { return }
                let result = await restarter.handle(restartSwitch(SessionTarget(configDir: "/profiles/c"), mode: .keep))
                keepReport.mutate { $0 = result }
                list.update("s1") { $0.state = .idle }
            }
        }

        let first = await restarter.handle(restartSwitch())

        #expect(first == .report(SessionSwitchReport(outcomes: ["s1": .restarted], reloadVSCode: false)))
        #expect(keepReport.value == .report(SessionSwitchReport(outcomes: [:], reloadVSCode: false)))
        #expect(terminals.calls.count == 1)
    }

    @Test func aResumedSessionThatNeverAppearsIsAFailedRelaunchNotBusy() async {
        signaller.add(501)
        let list = SessionList([makeSession(pid: 501)])
        let restarter = SessionRestarter(sessions: list.provider, signaller: signaller, terminals: terminals,
                                         clock: clock, root: testRoot)
        let landed: LockedBox<Task<SwitchSessionsResult, Never>?> = LockedBox(nil)
        terminals.onRelaunch.mutate { hook in
            hook = {
                list.rows.mutate { $0 = [] }
                landed.mutate { $0 = Task { await restarter.handle(restartSwitch(SessionTarget(configDir: "/p/c"))) } }
                _ = await eventually { await restarter.jobTarget(for: "s1") == SessionTarget(configDir: "/p/c") }
            }
        }

        let outcome: RestartOutcome? = switch await restarter.handle(restartSwitch()) {
        case let .report(report): report.outcomes["s1"]
        case .ask: nil
        }
        _ = await landed.value?.value

        #expect(outcome == .relaunchFailed)
    }
}

@Suite struct RegistryOwnershipTests {
    private let clock = FakeClock()

    @Test func twoFilesClaimingOneLiveProcessAreBothListedAndNeverTouched() async throws {
        let home = try TempHome()
        var old = hookFields(id: "old", pid: 501)
        old["updatedAt"] = 1_764_399_000
        try writeSessionFile(home, old)
        try writeSessionFile(home, hookFields(id: "new", pid: 501))
        let scanner = FakeScanner(processTree(terminalApp, claudePid: 501))
        let registry = SessionRegistry(root: home.root, scanner: scanner, clock: clock, profiles: { [] })
        _ = await registry.refresh()
        clock.advance(by: 120)
        let rows = await registry.refresh()

        #expect(Set(rows.map(\.id)) == ["old", "new"])
        #expect(rows.allSatisfy { $0.state == .idle && $0.agentTeam })
        #expect(rows.allSatisfy { RestartPlanner.untouchable($0) == .agentTeam })
    }

    @Test func aTtyThatIsNotAPseudoTerminalSkipsTheFile() async throws {
        let home = try TempHome()
        try writeSessionFile(home, hookFields(id: "s1", pid: 501, tty: "console"))
        let scanner = FakeScanner(processTree(terminalApp, claudePid: 501))
        let rows = await SessionRegistry(root: home.root, scanner: scanner, clock: clock, profiles: { [] }).refresh()

        #expect(rows.allSatisfy { $0.fromProcessScanOnly })
    }

    @Test func aCrashedFileRewrittenMeanwhileIsNotRemoved() async throws {
        let home = try TempHome()
        let file = try writeSessionFile(home, hookFields(id: "s1", pid: 501))
        let registry = SessionRegistry(root: home.root, scanner: FakeScanner(), clock: clock, profiles: { [] })
        #expect(await registry.refresh().map(\.state) == [.endedUnexpectedly])

        clock.advance(by: 30)
        var rewritten = hookFields(id: "s1", pid: 501)
        rewritten["updatedAt"] = 1_764_400_090
        try writeSessionFile(home, rewritten)
        clock.advance(by: 31)

        #expect(await registry.refresh().map(\.state) == [.endedUnexpectedly])
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aSessionsFolderSwappedForASymlinkLosesNothing() async throws {
        let home = try TempHome()
        try writeSessionFile(home, hookFields(id: "s1", pid: 501))
        let registry = SessionRegistry(root: home.root, scanner: FakeScanner(), clock: clock, profiles: { [] })
        _ = await registry.refresh()

        let sessions = home.root.switchboardDir.appendingPathComponent("sessions")
        let elsewhere = home.url.appendingPathComponent("elsewhere")
        try FileManager.default.moveItem(at: sessions, to: elsewhere)
        try FileManager.default.createSymbolicLink(at: sessions, withDestinationURL: elsewhere)
        clock.advance(by: 61)
        _ = await registry.refresh()

        #expect(FileManager.default.fileExists(atPath: elsewhere.appendingPathComponent("s1.json").path))
    }

    @Test func aScanOnlyRowsFolderIsLookedUpOnce() async throws {
        let home = try TempHome()
        let scanner = FakeScanner(processTree(terminalApp, claudePid: 501))
        scanner.folders.mutate { $0 = [501: "/code/app"] }
        let registry = SessionRegistry(root: home.root, scanner: scanner, clock: clock, profiles: { [] })

        for _ in 0..<3 { #expect(await registry.refresh().first?.cwd == "/code/app") }
        #expect(scanner.folderLookups.value == 1)
    }
}
