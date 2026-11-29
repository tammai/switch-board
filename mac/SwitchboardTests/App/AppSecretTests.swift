import Foundation
import Testing
@testable import SwitchboardShared

// Constitution II: the token the endpoint reads never reaches what the app shows, stores or logs.
@MainActor
@Suite struct AppSecretTests {
    @Test func noByteOfTheTokenLeavesTheKeychainRead() async throws {
        let harness = try AppHarness()
        let token = fakeAccessToken()
        harness.seedDefaultCredentials(token: token)
        let body = try usageFixture("endpoint.full.json")
        let answer = HTTPResponse(status: 200, headers: [:], body: body)
        harness.http.respond(to: UsageEndpointPoller.endpoint, with: answer)
        await harness.model.launch(startLoops: false)
        try await harness.addAccount("acc-a", label: "Work")
        await harness.model.updateSettings { $0.usageEndpoint = true }

        await harness.model.refreshUsage()
        await harness.model.switchCode(to: "acc-a")
        await harness.model.outcomesHandled(atLeast: 1)
        try writeSessionFile(harness.home, hookFields(state: "needs_you", event: "Notification"))
        harness.scanner.processes.mutate { $0 = processTree(terminalApp, claudePid: 501) }
        await harness.model.reloadSessions()
        await harness.model.sessionsDashboard.stop(harness.model.sessionsDashboard.items.map(\.id))
        await harness.model.reload()
        harness.model.shutdown()

        #expect(!harness.model.sessionsDashboard.items.isEmpty)

        #expect(!harness.keychain.recordedSecretReads.isEmpty)
        let secret = String(token.suffix(24))
        var shown = harness.notifier.posted.flatMap { [$0.title, $0.body] + $0.payload.values }
        shown += harness.model.accounts.flatMap { [$0.label, $0.accessibilityLabel, $0.fiveHour.text, $0.weekly.text] }
        shown += harness.model.activity.map(\.text)
        shown += [harness.model.message ?? "", harness.model.orcaStatus, harness.model.dataAge ?? "",
                  harness.model.addAccountStatus ?? ""]
        shown += harness.model.sessionsDashboard.items.flatMap {
            [$0.project, $0.accountLabel, $0.stateText, $0.placeText, $0.detailHint, $0.accessibilityLabel]
        }
        let question = harness.model.sessionsDashboard.stopQuestion
        shown += [harness.model.sessionsDashboard.notice ?? "", question?.title ?? "", question?.message ?? ""]
        shown += harness.model.usage.flatMap { [$0.label] + $0.resets }
        shown += harness.model.integrations.compactMap(\.message)
        #expect(!shown.contains { $0.contains(secret) })
        #expect(!harness.logs.lines.contains { $0.contains(secret) })
        let database = harness.home.root.databaseFile
        for file in [database, URL(fileURLWithPath: database.path + "-wal")]
        where FileManager.default.fileExists(atPath: file.path) {
            let data = try Data(contentsOf: file)
            #expect(data.range(of: Data(secret.utf8)) == nil)
        }
    }
}
