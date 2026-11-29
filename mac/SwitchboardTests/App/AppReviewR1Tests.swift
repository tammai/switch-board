import Foundation
import Testing
@testable import SwitchboardShared

private let vscodeSettings = "Library/Application Support/Code/User/settings.json"

/// Work (active), Personal and Third after launch; VS Code's settings file exists.
@MainActor
private func threeAccounts(_ harness: AppHarness) async throws -> [URL] {
    try harness.home.write(#"{"editor.fontSize":13}"#, to: vscodeSettings)
    await harness.model.launch(startLoops: false)
    let dirs = [try await harness.addAccount("acc-a", label: "Work"),
                try await harness.addAccount("acc-b", label: "Personal"),
                try await harness.addAccount("acc-c", label: "Third")]
    await harness.model.switchCode(to: "acc-a")
    await harness.model.outcomesHandled(atLeast: 1)
    return dirs
}

/// One idle session in Terminal.app on `configDir`, whose process exits on SIGINT.
@MainActor
private func idleSession(_ harness: AppHarness, on configDir: URL, app: String = terminalApp) throws {
    try writeSessionFile(harness.home, hookFields(configDir: configDir.path))
    harness.scanner.processes.mutate { $0 = processTree(app, claudePid: 501) }
    harness.signaller.add(501)
}

@MainActor
private func vscodeHolds(_ harness: AppHarness, _ dir: URL) -> Bool {
    guard let data = try? Data(contentsOf: harness.home.url.appendingPathComponent(vscodeSettings)),
          let text = String(data: data, encoding: .utf8) else { return false }
    return text.replacingOccurrences(of: "\\/", with: "/").contains(dir.standardizedFileURL.path)
}

// Review round 1 of F8: every finding's failing test first.
@MainActor
@Suite struct AppReviewR1Tests {
    // H1: a switch's *On switch* restarts don't hold up the next switch's steps (contract A2.1, SR3.6).
    @Test func aSecondSwitchIsNotHeldByTheFirstSwitchsRestart() async throws {
        let harness = try AppHarness()
        let dirs = try await threeAccounts(harness)
        await harness.model.setIntegration(.vscode, on: true)
        await harness.model.updateSettings { $0.onSwitch = .restart }
        try idleSession(harness, on: dirs[0])
        let sawThirdApplied = LockedBox<Bool?>(nil)
        let model = harness.model
        harness.terminals.onRelaunch.mutate {
            $0 = { @Sendable in
                guard sawThirdApplied.value == nil else { return }
                sawThirdApplied.mutate { $0 = false }
                await model.switchCode(to: "acc-c")
                let applied = await eventually { await vscodeHolds(harness, dirs[2]) }
                sawThirdApplied.mutate { $0 = applied }
            }
        }

        await harness.model.switchCode(to: "acc-b")
        await harness.model.outcomesHandled(atLeast: 3)

        #expect(sawThirdApplied.value == true)
        #expect(harness.notifier.posted.last { $0.id == "switch" }?.title.hasPrefix("Switched to Third") == true)
    }

    // H3: restart mode passes the new config dir and reports the restart.
    @Test func restartModeRelaunchesAnIdleSessionOnTheNewAccount() async throws {
        let harness = try AppHarness()
        let dirs = try await threeAccounts(harness)
        await harness.model.updateSettings { $0.onSwitch = .restart }
        try idleSession(harness, on: dirs[0])

        await harness.model.switchCode(to: "acc-b")
        await harness.model.outcomesHandled(atLeast: 2)

        let typed = harness.terminals.calls.compactMap { call -> String? in
            if case let .type(command, _) = call { return command }
            return nil
        }
        #expect(typed.count == 1)
        #expect(typed.first?.contains("CLAUDE_CONFIG_DIR='\(dirs[1].path)'") == true)
        #expect(harness.notifier.posted.last?.title == "Switched to Personal · 1 restarted")
    }

    // H3: System default clears VS Code's entry.
    @Test func switchingToSystemDefaultClearsVSCodesEntry() async throws {
        let harness = try AppHarness()
        let dirs = try await threeAccounts(harness)
        await harness.model.setIntegration(.vscode, on: true)
        #expect(vscodeHolds(harness, dirs[0]))

        await harness.model.switchCode(to: Account.systemId)
        await harness.model.outcomesHandled(atLeast: 2)

        #expect(!vscodeHolds(harness, dirs[0]))
    }

    // H3: a VS Code session asks for a reload in the summary.
    @Test func aVSCodeSessionAddsTheReloadLine() async throws {
        let harness = try AppHarness()
        let dirs = try await threeAccounts(harness)
        try idleSession(harness, on: dirs[0], app: vscodeApp)

        await harness.model.switchCode(to: "acc-b")
        await harness.model.outcomesHandled(atLeast: 2)

        #expect(harness.notifier.posted.last?.body == "Reload VS Code to use Personal")
    }

    // H2: no *Ask* for an Orca switch while its notifications are off.
    @Test func anOrcaSwitchAsksNothingWhenItsNotificationsAreOff() async throws {
        let harness = try AppHarness(orca: .running)
        try harness.answerOrcaList(selecting: AppHarness.orcaA)
        await harness.model.launch(startLoops: false)
        await harness.model.updateSettings {
            $0.onSwitch = .ask
            $0.notifyOnOrcaSwitch = false
        }
        try idleSession(harness, on: harness.orcaHome(AppHarness.orcaA))
        await harness.model.reloadSessions()

        try harness.answerOrcaList(selecting: AppHarness.orcaB)
        await harness.model.tickOrca()
        await harness.model.outcomesHandled(atLeast: 1)

        #expect(harness.notifier.posted.isEmpty)
    }

    // M1: *Ask* with nothing to restart posts the summary instead of a question.
    @Test func askWithNothingToRestartPostsTheSummary() async throws {
        let harness = try AppHarness()
        _ = try await threeAccounts(harness)
        await harness.model.updateSettings { $0.onSwitch = .ask }

        await harness.model.switchCode(to: "acc-b")
        await harness.model.outcomesHandled(atLeast: 2)

        let last = try #require(harness.notifier.posted.last)
        #expect(last.id == "switch")
        #expect(last.title == "Switched to Personal")
        #expect(last.actions.isEmpty)
    }

    // M2: two changes started together are both kept.
    @Test func settingsChangesStartedTogetherAreBothStored() async throws {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)
        let model = harness.model

        async let first: Void = model.updateSettings { $0.restartMaxWaitSec += 30 }
        async let second: Void = model.updateSettings { $0.shareHistory = false }
        async let third: Void = model.updateSettings { $0.restartMaxWaitSec += 30 }
        _ = await (first, second, third)

        let stored = try await harness.vault.settings()
        #expect(stored.restartMaxWaitSec == 180)
        #expect(stored.shareHistory == false)
        #expect(harness.model.settings == stored)
    }

    // M3: an action chosen while the app is still launching is carried out once it has launched.
    @Test func aNotificationActionDuringLaunchRunsAfterIt() async throws {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)
        try await harness.addAccount("acc-b", label: "Personal")
        harness.model.shutdown()
        let relaunched = try AppHarness(home: harness.home)
        let model = relaunched.model

        let action = Task { await model.handleNotificationAction(.switchAccount, payload: ["accountId": "acc-b"]) }
        await Task.yield()
        await model.launch(startLoops: false)
        await action.value

        #expect(try await relaunched.vault.activeState(.code)?.accountId == "acc-b")
    }

    // M4: turning *Use Orca* on is not an Orca start: nothing pending is pushed.
    @Test func turningUseOrcaOnDoesNotPushAPendingChange() async throws {
        let harness = try AppHarness(orca: .running)
        try harness.answerOrcaList(selecting: AppHarness.orcaA)
        await harness.model.launch(startLoops: false)
        await harness.model.updateSettings { $0.useOrca = false }
        await harness.model.tickOrca()
        try await harness.storePendingNativeSwitch(to: Account.systemId)

        await harness.model.updateSettings { $0.useOrca = true }
        await harness.model.tickOrca()
        await harness.model.tickOrca()

        #expect(harness.orcaSelectCalls.isEmpty)
    }

    // S-1: a status read that failed says nothing about Orca starting: nothing pending is pushed.
    @Test func aFailedStatusReadAtLaunchDoesNotAllowAPush() async throws {
        let harness = try AppHarness(orca: .running)
        try harness.answerOrcaList(selecting: AppHarness.orcaA)
        try harness.failOrcaStatus()
        await harness.model.launch(startLoops: false)
        try await harness.storePendingNativeSwitch(to: Account.systemId)

        try harness.setOrca(running: true)
        await harness.model.tickOrca()
        await harness.model.tickOrca()

        #expect(harness.orcaSelectCalls.isEmpty)
    }

    // M5: a VS Code update that fails is said, not only logged.
    @Test func aVSCodeUpdateThatFailsIsShown() async throws {
        let harness = try AppHarness()
        _ = try await threeAccounts(harness)
        await harness.model.setIntegration(.vscode, on: true)
        try harness.home.write("{ // a comment VS Code allows\n}", to: vscodeSettings)

        await harness.model.switchCode(to: "acc-b")
        await harness.model.outcomesHandled(atLeast: 2)

        #expect(harness.notifier.posted.last?.body.contains("VS Code wasn't updated") == true)
        #expect(harness.model.message?.contains("VS Code wasn't updated") == true)
    }

    // M7: the previous account comes from the switch, not from whatever the popover last read.
    @Test func thePreviousAccountSurvivesAReloadBeforeTheHandler() async throws {
        let harness = try AppHarness()
        let dirs = try await threeAccounts(harness)
        try writeSessionFile(harness.home, hookFields(configDir: dirs[0].path))
        harness.scanner.processes.mutate { $0 = processTree(terminalApp, claudePid: 501) }

        await harness.model.switchCode(to: "acc-b")
        await harness.model.reload()
        await harness.model.outcomesHandled(atLeast: 2)

        #expect(harness.notifier.posted.last?.title == "Switched to Personal · 1 still on Work")
    }

    // UI-6: a row whose profile is missing offers no switch.
    @Test func aMissingProfileCannotBeSwitchedTo() {
        let now = usageEpoch
        let account = Account(id: "a", label: "A", color: nil, email: nil, accountUuid: nil, orgUuid: nil,
                              orgName: nil, plan: nil, owner: .switchboard, orcaAccountId: nil, removedInOrca: false,
                              createdAt: now, updatedAt: now, orcaSyncedAt: nil)
        let utc = TimeZone(identifier: "UTC")!
        let missing = AccountRow.make(account: account, profileStatus: .missing, usage: nil, isActive: false,
                                      now: now, timeZone: utc)
        let ready = AccountRow.make(account: account, profileStatus: .ready, usage: nil, isActive: false, now: now,
                                    timeZone: utc)
        #expect(!missing.canSwitch)
        #expect(ready.canSwitch)
    }
}
