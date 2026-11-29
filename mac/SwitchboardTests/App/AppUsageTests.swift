import Foundation
import Testing
@testable import SwitchboardShared

// Contract A4.2, A3.4: usage targets, coalesced refreshes and threshold notifications.
@MainActor
@Suite struct AppUsageTests {
    @Test func targetsCarryTheStoredConfigDirText() async throws {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)
        let dir = try await harness.addAccount("acc-a", label: "Work")

        let targets = try await harness.model.usageTargets()

        let system = try #require(targets.first { $0.accountId == Account.systemId })
        #expect(system.configDir == harness.home.root.claudeDefaultDir)
        #expect(system.configDirPath == nil)
        let work = try #require(targets.first { $0.accountId == "acc-a" })
        #expect(work.configDirPath == dir.path)
        #expect(work.configDir == URL(fileURLWithPath: dir.path))
    }

    @Test func refreshesAskedForWhileOneRunsCollapseIntoOneMore() async throws {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)
        let before = harness.model.usageRuns

        async let first: Void = harness.model.refreshUsage()
        async let second: Void = harness.model.refreshUsage()
        async let third: Void = harness.model.refreshUsage()
        async let fourth: Void = harness.model.refreshUsage()
        _ = await (first, second, third, fourth)

        #expect(harness.model.usageRuns - before <= 2)
        #expect(harness.model.usageRuns - before >= 1)
    }

    @Test func aThresholdNamesTheAccountWithMostHeadroomAndItsActionSwitches() async throws {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)
        let work = try await harness.addAccount("acc-a", label: "Work")
        let personal = try await harness.addAccount("acc-b", label: "Personal")
        try harness.writeFeed(configDir: work, fiveHour: 85)
        try harness.writeFeed(configDir: personal, fiveHour: 12)

        await harness.model.refreshUsage()

        let alert = try #require(harness.notifier.posted.first { $0.id.hasPrefix("threshold-") })
        #expect(alert.id == "threshold-acc-a-fiveHour")
        #expect(alert.title == "Work is at 80 % of its 5-hour limit")
        #expect(alert.body == "Personal has the most headroom.")
        #expect(alert.actions == [.switchAccount])
        #expect(alert.actionTitles[.switchAccount] == "Switch to Personal")

        await harness.model.handleNotificationAction(.switchAccount, payload: alert.payload)

        #expect(try await harness.vault.activeState(.code)?.accountId == "acc-b")
    }

    @Test func withoutAnotherAccountTheThresholdHasNoAction() {
        let event = UsageThresholdEvent(accountId: "acc-a", window: .sevenDay, threshold: 95, pct: 96,
                                        suggestedAccountId: nil)

        let alert = AppNotifications.threshold(event, label: "Work", suggestedLabel: nil)

        #expect(alert.title == "Work is at 95 % of its weekly limit")
        #expect(alert.body == "No other account has more headroom.")
        #expect(alert.actions.isEmpty)
    }
}

// Contract U4.1 (CR-8): no token is remembered for the poll interval; a token is never kept.
@Suite struct NoTokenCacheTests {
    @Test func noTokenIsAskedOncePerIntervalAndAFoundTokenIsNeverCached() async throws {
        let home = try TempHome()
        let keychain = FakeKeychain()
        let clock = FakeClock()
        let provider = KeychainUsageTokenProvider(keychain: keychain, home: home.url,
                                                  environment: ["USER": "someone"], clock: clock)
        let target = UsageTarget(accountId: Account.systemId, configDir: home.root.claudeDefaultDir,
                                 pollInterval: 300)

        #expect(await provider.token(for: target) == nil)
        #expect(await provider.token(for: target) == nil)
        #expect(keychain.recordedSecretReads.count == 1)

        clock.advance(by: 301)
        let expires = Int((clock.now().timeIntervalSince1970 + 3_600) * 1_000)
        let json = #"{"claudeAiOauth":{"accessToken":"\#(fakeAccessToken())","expiresAt":\#(expires)}}"#
        keychain.seed(service: ClaudeKeychainNaming.defaultService, account: "someone", data: Data(json.utf8))
        #expect(await provider.token(for: target) != nil)
        #expect(await provider.token(for: target) != nil)
        #expect(keychain.recordedSecretReads.count == 3)
    }
}

// Contract U4.4: the endpoint, and with it the Keychain secret, only once the user turns it on.
@MainActor
@Suite struct EndpointOptInTests {
    @Test func theEndpointIsPolledOnlyAfterTheSettingIsTurnedOn() async throws {
        let harness = try AppHarness()
        harness.seedDefaultCredentials(token: fakeAccessToken())
        let body = try usageFixture("endpoint.full.json")
        let answer = HTTPResponse(status: 200, headers: [:], body: body)
        harness.http.respond(to: UsageEndpointPoller.endpoint, with: answer)
        await harness.model.launch(startLoops: false)
        await harness.model.refreshUsage()
        #expect(harness.http.recordedRequests.isEmpty)
        #expect(harness.keychain.recordedSecretReads.isEmpty)
        #expect(harness.model.settings.usageEndpoint == false)

        await harness.model.updateSettings { $0.usageEndpoint = true }
        await harness.model.refreshUsage()

        #expect(try await harness.vault.settings().usageEndpoint)
        #expect(harness.http.recordedRequests.count == 1)
        #expect(!harness.keychain.recordedSecretReads.isEmpty)
    }
}
