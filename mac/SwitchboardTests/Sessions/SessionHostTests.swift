import Foundation
import Testing
@testable import SwitchboardShared

// launchd → each (executable, tty) in turn → claude on the last link's tty.
private func chain(_ links: [(String, String?)], claudeTTY: String? = nil) -> [ScannedProcess] {
    var processes = [ScannedProcess(pid: 1, ppid: 0, tty: nil, executable: "/sbin/launchd")]
    for (index, link) in links.enumerated() {
        processes.append(ScannedProcess(pid: Int32(index + 10), ppid: index == 0 ? 1 : Int32(index + 9),
                                        tty: link.1, executable: link.0))
    }
    processes.append(ScannedProcess(pid: 501, ppid: Int32(links.count + 9), tty: claudeTTY ?? links.last?.1 ?? nil,
                                    executable: claudeExecutable))
    return processes
}

private func row(_ scan: [ScannedProcess], fileTTY: String? = nil) async throws -> RunningSession {
    let home = try TempHome()
    try writeSessionFile(home, hookFields(id: "s1", pid: 501, tty: fileTTY))
    let rows = await SessionRegistry(root: home.root, scanner: FakeScanner(scan), clock: FakeClock(),
                                     profiles: { [] }).refresh()
    return try #require(rows.first { $0.id == "s1" })
}

@Suite struct SessionHostTests {
    @Test(arguments: ["/usr/local/bin/abduco", "/opt/homebrew/bin/dtach", "SCREEN", "/opt/homebrew/bin/tmate",
                      "/usr/libexec/someterm", "/usr/local/bin/etserver"])
    func aHostOutsideAnAppBundleIsUnknown(host: String) async throws {
        #expect(try await row(chain([(host, nil), ("-zsh", "ttys009")])).place == .unknown)
    }

    @Test(arguments: ["sshd: me@ttys001", "/usr/libexec/sshd-session", "/usr/sbin/SSHD", "mosh-server",
                      "/usr/local/bin/etserver"])
    func remoteHostsAreFoundByPrefix(host: String) async throws {
        let session = try await row(chain([(host, nil), ("-zsh", "ttys001")]))
        #expect(session.remote)
        #expect(RestartPlanner.untouchable(session) != nil)
    }

    @Test func iTermsServerInApplicationSupportIsITerm() async throws {
        let server = "/Users/example/Library/Application Support/iTerm2/iTermServer-3.5.0"
        #expect(try await row(chain([(itermApp, nil), (server, nil), ("-zsh", "ttys004")])).place == .iterm)
    }

    @Test func aClaudeThatReplacedItsShellIsUnknown() async throws {
        #expect(try await row(chain([(terminalApp, nil), ("/usr/bin/login", "ttys003")])).place == .unknown)
        #expect(try await row(chain([(terminalApp, nil)], claudeTTY: "ttys003")).place == .unknown)
    }

    @Test(arguments: ["-tcsh", "/bin/csh"])
    func cshFamilyShellsAreNotPromptsSwitchboardTypesInto(shell: String) async throws {
        #expect(try await row(chain([(terminalApp, nil), (shell, "ttys003")])).place == .unknown)
    }

    @Test func aTtyMissingFromTheFileComesFromTheScan() async throws {
        let session = try await row(processTree(terminalApp, claudePid: 501, tty: "ttys005"))
        #expect(session.tty == "ttys005")
        #expect(session.place == .terminal)
    }

    @Test func theOwnerOfAPidIsChosenAmongFilesOnItsTty() async throws {
        let home = try TempHome()
        var stale = hookFields(id: "stale", pid: 501, tty: "ttys009")
        stale["updatedAt"] = 1_764_400_999
        try writeSessionFile(home, stale)
        try writeSessionFile(home, hookFields(id: "live", pid: 501, tty: "ttys003"))
        let scanner = FakeScanner(processTree(terminalApp, claudePid: 501))
        let rows = await SessionRegistry(root: home.root, scanner: scanner, clock: FakeClock(), profiles: { [] })
            .refresh()
        let states = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.state) })

        #expect(states == ["live": .idle, "stale": .endedUnexpectedly])
        #expect(rows.first { $0.id == "live" }?.agentTeam == false)
    }

    @Test(arguments: ["", "profiles/b", "/p/b\u{2028}"])
    func aTargetThatIsNotOneAbsolutePathIsRefusedBeforeAnySignal(target: String) async {
        let clock = FakeClock()
        let signaller = FakeSignaller(clock: clock)
        signaller.add(501)
        let terminals = FakeTerminals()
        let restarter = SessionRestarter(sessions: SessionList([makeSession(pid: 501)]).provider, signaller: signaller,
                                         terminals: terminals, clock: clock, root: testRoot)

        let result = await restarter.handle(restartSwitch(SessionTarget(configDir: target)))

        #expect(result == .report(SessionSwitchReport(outcomes: ["s1": .unsafeCommand], reloadVSCode: false)))
        #expect(signaller.sent.isEmpty)
        #expect(terminals.prepared.value.isEmpty)
    }

    @Test func theNewWindowCheckDoesNotLaunchTerminal() {
        let script = AppleScriptTerminalController.arguments(.checkWindow, .terminal, []).joined(separator: "\n")
        #expect(script.contains("if application \"Terminal\" is running then"))
        #expect(!script.contains("activate") && !script.contains("do script"))
    }
}
