import Foundation
import Testing
@testable import SwitchboardShared

/// Two Switchboard accounts, Work (active) and Personal, after launch.
@MainActor
private func twoAccounts(_ harness: AppHarness) async throws -> (work: URL, personal: URL) {
    await harness.model.launch(startLoops: false)
    let work = try await harness.addAccount("acc-a", label: "Work")
    let personal = try await harness.addAccount("acc-b", label: "Personal")
    await harness.model.switchCode(to: "acc-a")
    await harness.model.outcomesHandled(atLeast: 1)
    return (work, personal)
}

/// One idle session in Terminal.app running on `configDir`.
@MainActor
private func runSession(_ harness: AppHarness, on configDir: URL) throws {
    try writeSessionFile(harness.home, hookFields(configDir: configDir.path))
    harness.scanner.processes.mutate { $0 = processTree(terminalApp, claudePid: 501) }
}

// Contract A2, A3.1–A3.3: what follows a switch, and what the user is told.
@MainActor
@Suite struct AppSwitchTests {
    @Test func aSwitchKeepsSessionsAndSaysWhichStayOnTheOldAccount() async throws {
        let harness = try AppHarness()
        let dirs = try await twoAccounts(harness)
        try runSession(harness, on: dirs.work)

        await harness.model.switchCode(to: "acc-b")
        await harness.model.outcomesHandled(atLeast: 2)

        let last = try #require(harness.notifier.posted.last)
        #expect(last.id == "switch")
        #expect(last.title == "Switched to Personal · 1 still on Work")
        #expect(last.body == "")
        #expect(try await harness.vault.activeState(.code)?.accountId == "acc-b")
    }

    @Test func theSummaryCountsRestartedBusyAndKeptAndAsksForAVSCodeReload() {
        let report = SessionSwitchReport(outcomes: ["a": .restarted, "b": .restarted, "c": .restarted,
                                                    "d": .stillBusy, "e": .kept, "f": .kept],
                                         reloadVSCode: true)

        let notification = AppNotifications.switched(to: "Personal", from: "Work", report: report)

        #expect(notification.id == "switch")
        #expect(notification.title == "Switched to Personal · 3 restarted · 1 still running (busy) · 2 still on Work")
        #expect(notification.body == "Reload VS Code to use Personal")
        #expect(notification.actions.isEmpty)
    }

    @Test func askEachTimeOffersRestartAndKeepAndTheAnswerReachesTheRestarter() async throws {
        let harness = try AppHarness()
        let dirs = try await twoAccounts(harness)
        await harness.model.updateSettings { $0.onSwitch = .ask }
        try runSession(harness, on: dirs.work)

        await harness.model.switchCode(to: "acc-b")
        await harness.model.outcomesHandled(atLeast: 2)

        let ask = try #require(harness.notifier.posted.last)
        #expect(ask.id == "ask")
        #expect(ask.title == "Switched to Personal")
        #expect(ask.body.hasPrefix("Restart 1 running session on Personal?"))
        #expect(ask.body.contains("app"))
        #expect(ask.actions == [.restart, .keep])
        #expect(ask.payload["switchId"] != nil)

        await harness.model.handleNotificationAction(.keep, payload: ask.payload)

        let answer = try #require(harness.notifier.posted.last)
        #expect(answer.id == "switch")
        #expect(answer.title == "Switched to Personal · 1 still on Work")
    }

    @Test func aFailedSwitchSaysSoAndRunsNoOnSwitch() async throws {
        let harness = try AppHarness()
        let dirs = try await twoAccounts(harness)
        try FileManager.default.removeItem(at: dirs.personal)
        let before = harness.notifier.posted.count

        await harness.model.switchCode(to: "acc-b")

        let posted = Array(harness.notifier.posted.dropFirst(before))
        #expect(posted.count == 1)
        #expect(posted.first?.id == "switch")
        #expect(posted.first?.title == "Couldn't switch to Personal")
        #expect(try await harness.vault.activeState(.code)?.accountId == "acc-a")
    }

    @Test func anOrcaSwitchNotifiesOnlyWhenTheSettingIsOn() async throws {
        for notify in [true, false] {
            let harness = try AppHarness(orca: .running)
            try harness.answerOrcaList(selecting: AppHarness.orcaA)
            await harness.model.launch(startLoops: false)
            await harness.model.updateSettings { $0.notifyOnOrcaSwitch = notify }

            try harness.answerOrcaList(selecting: AppHarness.orcaB)
            await harness.model.tickOrca()
            await harness.model.outcomesHandled(atLeast: 1)

            let switches = harness.notifier.posted.filter { $0.id == "switch" }
            #expect(switches.count == (notify ? 1 : 0))
            if notify { #expect(switches.first?.title.hasPrefix("Switched to user1@example.com") == true) }
        }
    }
}

/// Whether any string value inside a JSON document equals `text`.
private func json(_ data: Data, containsString text: String) -> Bool {
    func search(_ value: Any) -> Bool {
        if let string = value as? String { return string == text }
        if let object = value as? [String: Any] { return object.values.contains(where: search) }
        if let array = value as? [Any] { return array.contains(where: search) }
        return false
    }
    return (try? JSONSerialization.jsonObject(with: data)).map(search) ?? false
}

// Contract A2.1: VS Code's setting follows a switch only when its integration is installed.
@MainActor
@Suite struct AppVSCodeTests {
    private let settingsPath = "Library/Application Support/Code/User/settings.json"

    @Test func withTheIntegrationInstalledASwitchSetsTheNewConfigDir() async throws {
        let harness = try AppHarness()
        try harness.home.write(#"{"editor.fontSize":13}"#, to: settingsPath)
        let dirs = try await twoAccounts(harness)
        await harness.model.setIntegration(.vscode, on: true)
        #expect(harness.model.integrations.first { $0.name == .vscode }?.isOn == true)

        await harness.model.switchCode(to: "acc-b")
        await harness.model.outcomesHandled(atLeast: 2)

        let data = try Data(contentsOf: harness.home.url.appendingPathComponent(settingsPath))
        #expect(json(data, containsString: dirs.personal.standardizedFileURL.path))
    }

    @Test func withoutTheIntegrationVSCodesFileIsNotTouched() async throws {
        let harness = try AppHarness()
        try harness.home.write(#"{"editor.fontSize":13}"#, to: settingsPath)
        _ = try await twoAccounts(harness)
        let before = try Data(contentsOf: harness.home.url.appendingPathComponent(settingsPath))

        await harness.model.switchCode(to: "acc-b")
        await harness.model.outcomesHandled(atLeast: 2)

        #expect(try Data(contentsOf: harness.home.url.appendingPathComponent(settingsPath)) == before)
    }
}
