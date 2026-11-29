import Foundation
import Testing
@testable import SwitchboardShared

// Contract A6.1, A5.3: Settings toggles and the Activity list.
@MainActor
@Suite struct AppSettingsTests {
    @Test func anIntegrationToggleInstallsAndUninstalls() async throws {
        let harness = try AppHarness()
        try harness.home.write("export PATH=/usr/bin\n", to: ".zshrc")
        let original = try Data(contentsOf: harness.home.url.appendingPathComponent(".zshrc"))
        await harness.model.launch(startLoops: false)

        await harness.model.setIntegration(.shell, on: true)
        #expect(harness.model.integrations.first { $0.name == .shell }?.isOn == true)
        let installed = try String(contentsOf: harness.home.url.appendingPathComponent(".zshrc"), encoding: .utf8)
        #expect(installed.contains("# >>> switchboard >>>"))

        await harness.model.setIntegration(.shell, on: false)
        #expect(harness.model.integrations.first { $0.name == .shell }?.isOn == false)
        #expect(try Data(contentsOf: harness.home.url.appendingPathComponent(".zshrc")) == original)
    }

    @Test func aRefusedInstallShowsWhyAndTheToggleStaysOff() async throws {
        let harness = try AppHarness()
        try harness.home.write(#"{"claudeCode.environmentVariables":[{"name":"CLAUDE_CONFIG_DIR","value":"/mine"}]}"#,
                               to: "Library/Application Support/Code/User/settings.json")
        await harness.model.launch(startLoops: false)

        await harness.model.setIntegration(.vscode, on: true)

        let toggle = try #require(harness.model.integrations.first { $0.name == .vscode })
        #expect(!toggle.isOn)
        #expect(toggle.message?.isEmpty == false)
    }

    @Test func settingsAreStoredAtOnce() async throws {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)

        await harness.model.updateSettings {
            $0.useOrca = false
            $0.onSwitch = .ask
            $0.restartMaxWaitSec = 300
            $0.shareHistory = false
            $0.notifyOnOrcaSwitch = false
        }

        let stored = try await harness.vault.settings()
        #expect(stored.useOrca == false)
        #expect(stored.onSwitch == .ask)
        #expect(stored.restartMaxWaitSec == 300)
        #expect(stored.shareHistory == false)
        #expect(stored.notifyOnOrcaSwitch == false)
        #expect(harness.model.settings == stored)
    }

    @Test func launchAtLoginIsStoredOnlyWhenTheLoginItemAgrees() async throws {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)

        await harness.model.setLaunchAtLogin(true)
        #expect(harness.loginItem.requests.value == [true])
        #expect(try await harness.vault.settings().launchAtLogin)

        harness.loginItem.refuses.mutate { $0 = true }
        await harness.model.setLaunchAtLogin(false)
        #expect(try await harness.vault.settings().launchAtLogin)
        #expect(harness.model.settings.launchAtLogin)
        #expect(harness.model.message?.isEmpty == false)
    }

    @Test func activityListsTheNewestSwitchesWithTheirResult() async throws {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)
        try await harness.addAccount("acc-a", label: "Work")
        try await harness.addAccount("acc-b", label: "Personal")
        let vault = try harness.vault
        let start = harness.clock.now()
        for index in 0..<22 {
            try await vault.append(SwitchEvent(id: "e\(index)", occurredAt: start.addingTimeInterval(Double(index)),
                                               surface: .code, via: .native, fromAccountId: "acc-a",
                                               toAccountId: "acc-b", result: .succeeded, restarted: 0,
                                               keptRunning: 0, error: nil))
        }
        try await vault.append(SwitchEvent(id: "last", occurredAt: start.addingTimeInterval(100), surface: .code,
                                           via: .orca, fromAccountId: "acc-b", toAccountId: "acc-a",
                                           result: .failed, restarted: 0, keptRunning: 0, error: "Orca: refused"))

        await harness.model.reload()

        #expect(harness.model.activity.count == 20)
        #expect(harness.model.activity.first?.text == "Personal → Work · via Orca · failed: Orca: refused")
        #expect(harness.model.activity.first?.succeeded == false)
        #expect(harness.model.activity.dropFirst().first?.text == "Work → Personal · natively")
    }
}
