import Foundation
import Testing
@testable import SwitchboardShared

private let vscodeSettings = "Library/Application Support/Code/User/settings.json"

/// Work (active) and Personal after launch, with the VS Code integration installed.
@MainActor
private func installedVSCode(_ harness: AppHarness) async throws {
    try harness.home.write(#"{"editor.fontSize":13}"#, to: vscodeSettings)
    await harness.model.launch(startLoops: false)
    try await harness.addAccount("acc-a", label: "Work")
    try await harness.addAccount("acc-b", label: "Personal")
    await harness.model.switchCode(to: "acc-a")
    await harness.model.outcomesHandled(atLeast: 1)
    await harness.model.setIntegration(.vscode, on: true)
}

// Review round 2 of F8.
@MainActor
@Suite struct AppReviewR2Tests {
    // H-1: Switchboard's entry removed by hand stays removed (contract I0.2, I0.7).
    @Test func aSwitchDoesNotUndoAHandEditToVSCodesSettings() async throws {
        let harness = try AppHarness()
        try await installedVSCode(harness)
        try harness.home.write(#"{"editor.fontSize":14}"#, to: vscodeSettings)
        let before = try Data(contentsOf: harness.home.url.appendingPathComponent(vscodeSettings))

        await harness.model.switchCode(to: "acc-b")
        await harness.model.outcomesHandled(atLeast: 2)

        #expect(try Data(contentsOf: harness.home.url.appendingPathComponent(vscodeSettings)) == before)
        #expect(harness.notifier.posted.last?.body.contains("VS Code wasn't updated") == true)
    }

    // H-1: an install that never finished is not written to by a switch.
    @Test func aSwitchDoesNotWriteForAnUnfinishedInstall() async throws {
        let harness = try AppHarness()
        try await installedVSCode(harness)
        let record = harness.home.root.appSupportDir.appendingPathComponent("integrations/vscode.json")
        var object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: record)) as? [String: Any])
        object["phase"] = "installing"
        try JSONSerialization.data(withJSONObject: object).write(to: record)
        let before = try Data(contentsOf: harness.home.url.appendingPathComponent(vscodeSettings))

        await harness.model.switchCode(to: "acc-b")
        await harness.model.outcomesHandled(atLeast: 2)

        #expect(try Data(contentsOf: harness.home.url.appendingPathComponent(vscodeSettings)) == before)
    }

    // L6: "switched from" is the account active after the launch steps, which may have followed Orca.
    @Test func theFirstSummaryNamesTheAccountLaunchLeftActive() async throws {
        let harness = try AppHarness(orca: .running)
        try harness.answerOrcaList(selecting: AppHarness.orcaA)
        await harness.model.launch(startLoops: false)
        try await harness.addAccount("acc-b", label: "Personal")
        try writeSessionFile(harness.home, hookFields(configDir: harness.orcaHome(AppHarness.orcaA).path))
        harness.scanner.processes.mutate { $0 = processTree(terminalApp, claudePid: 501) }

        await harness.model.switchCode(to: "acc-b")
        await harness.model.outcomesHandled(atLeast: 1)

        #expect(harness.notifier.posted.last?.title == "Switched to Personal · 1 still on user2@example.com")
    }

    // Round 3 L-1: a VS Code problem shown earlier goes away once a switch updates VS Code, whatever its origin.
    @Test func aVSCodeProblemClearsWhenAnOrcaSwitchUpdatesVSCode() async throws {
        let harness = try AppHarness(orca: .running)
        try harness.home.write(#"{"editor.fontSize":13}"#, to: vscodeSettings)
        try harness.answerOrcaList(selecting: AppHarness.orcaA)
        await harness.model.launch(startLoops: false)
        await harness.model.setIntegration(.vscode, on: true)
        harness.model.message = "VS Code wasn't updated: ~/Library/Application Support/Code/User/settings.json changed"

        try harness.answerOrcaList(selecting: AppHarness.orcaB)
        await harness.model.tickOrca()
        await harness.model.outcomesHandled(atLeast: 1)

        #expect(harness.model.message == nil)
    }

    // L1: a problem message goes away once the same step works again.
    @Test func aUsageProblemMessageClearsWhenUsageRefreshesAgain() async throws {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)
        harness.model.message = "Usage couldn't be refreshed: Switchboard couldn't read its accounts."

        await harness.model.refreshUsage()

        #expect(harness.model.message == nil)
    }
}

// M-1: the sessions read the restarter makes answer in call order, so an older switch's slower read can't land
// after a newer one's and retarget a restart to the older account.
@Suite struct OrderedSessionReadsTests {
    @Test func readsFinishInTheOrderTheyWereAsked() async throws {
        let gate = LockedBox<CheckedContinuation<Void, Never>?>(nil)
        let calls = LockedBox(0)
        let finished = LockedBox<[Int]>([])
        let reads = OrderedSessionReads {
            let call = calls.value + 1
            calls.mutate { $0 = call }
            if call == 1 { await withCheckedContinuation { continuation in gate.mutate { $0 = continuation } } }
            return [makeSession("s\(call)")]
        }

        async let first = Task { let rows = await reads.read(); finished.mutate { $0.append(1) }; return rows }.value
        #expect(await eventually { gate.value != nil })
        async let second = Task { let rows = await reads.read(); finished.mutate { $0.append(2) }; return rows }.value
        for _ in 0..<1_000 { await Task.yield() }
        #expect(finished.value.isEmpty)
        gate.value?.resume()
        let rows = await (first, second)

        #expect(finished.value == [1, 2])
        #expect(rows.0.map(\.id) == ["s1"])
        #expect(rows.1.map(\.id) == ["s2"])
    }
}
