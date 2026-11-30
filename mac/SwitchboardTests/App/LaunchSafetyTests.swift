import Foundation
import Testing
@testable import SwitchboardShared

// Contract A1: launching changes nothing the user owns, selects nothing in Orca and reads no Keychain secret.
@MainActor
@Suite struct LaunchSafetyTests {
    private func seedUserFiles(_ home: TempHome) throws {
        try home.write("export PATH=/usr/bin\n", to: ".zshrc")
        try home.write("alias ll='ls -l'\n", to: ".bashrc")
        try home.write("set -x EDITOR vim\n", to: ".config/fish/config.fish")
        try home.write(#"{"statusLine":{"type":"command","command":"my-status"},"hooks":{}}"#,
                       to: ".claude/settings.json")
        try home.write(#"{"oauthAccount":{"emailAddress":"me@example.com","accountUuid":"u1"}}"#, to: ".claude.json")
        try home.write(#"{"editor.fontSize":13}"#, to: "Library/Application Support/Code/User/settings.json")
    }

    @Test func launchWithOrcaRunningTouchesNothingOutsideItsOwnFolders() async throws {
        let home = try TempHome()
        try seedUserFiles(home)
        let harness = try AppHarness(orca: .running, home: home)
        try harness.answerOrcaList(selecting: AppHarness.orcaA)
        harness.seedDefaultCredentials(token: fakeAccessToken())
        let before = try harness.snapshotOutsideOwnFolders()

        await harness.model.launch(startLoops: false)
        // A switch Orca never got is pending (K3.2); launch must still not select anything in Orca (K3.4).
        try await harness.storePendingNativeSwitch(to: Account.systemId)
        await harness.model.tickOrca()
        await harness.model.refreshUsage()
        await harness.model.reloadSessions()

        #expect(harness.model.launchState == .ready)
        #expect(try harness.snapshotOutsideOwnFolders() == before)
        #expect(harness.orcaSelectCalls.isEmpty)
        #expect(harness.keychain.recordedSecretReads.isEmpty)
        #expect(harness.http.recordedRequests.isEmpty)
        #expect(harness.model.integrations.map(\.name).sorted { $0.rawValue < $1.rawValue }
                == [.hooks, .shell, .statusline, .vscode])
        #expect(harness.model.integrations.allSatisfy { !$0.isOn })
    }

    @Test func aPendingSwitchStoredBeforeLaunchIsNotPushedAtLaunch() async throws {
        let home = try TempHome()
        try seedUserFiles(home)
        let first = try AppHarness(orca: .running, home: home)
        try first.answerOrcaList(selecting: AppHarness.orcaA)
        await first.model.launch(startLoops: false)
        try await first.storePendingNativeSwitch(to: Account.systemId)
        first.model.shutdown()

        let orca = try #require(first.orca)
        let relaunched = try AppHarnessOnExistingOrca(home: home, orca: orca)
        await relaunched.model.launch(startLoops: false)
        await relaunched.model.tickOrca()

        #expect(first.orcaSelectCalls.isEmpty)
        #expect(relaunched.model.launchState == .ready)
    }

    @Test func aStoreThatCantOpenIsShownAndNothingRuns() async throws {
        let home = try TempHome()
        // A file where the Application Support folder must be: the Vault can't be created.
        try home.write("not a folder", to: "Library/Application Support/Switchboard")
        let harness = try AppHarness(orca: .absent, home: home)

        await harness.model.launch(startLoops: false)

        guard case .failed(let text) = harness.model.launchState else {
            Issue.record("expected a failed launch, got \(harness.model.launchState)")
            return
        }
        #expect(!text.isEmpty)
        #expect(harness.model.services == nil)
    }
}

/// A second app run over the same temp home, with the same fake `orca` already installed there.
@MainActor
struct AppHarnessOnExistingOrca {
    let model: AppModel

    init(home: TempHome, orca: FakeOrca) throws {
        let dependencies = AppDependencies(
            root: home.root, environment: ["USER": "someone"], keychain: FakeKeychain(),
            orcaCandidates: [orca.executable], orcaRunner: TerminatingProcessRunner(),
            makeHTTPClient: { _ in FakeHTTPClient() }, clock: FakeClock(), scanner: FakeScanner(),
            signaller: FakeSignaller(clock: FakeClock()), terminals: FakeTerminals(), workspace: FakeWorkspace(),
            notifier: RecordingNotifier(), loginItem: FakeLoginItem(), desktopApp: FakeDesktopApp(),
            logSink: { _, _ in },
            timeZone: TimeZone(identifier: "UTC")!)
        model = AppModel(dependencies: dependencies)
    }
}
