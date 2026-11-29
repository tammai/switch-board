import Foundation
import Testing
@testable import SwitchboardShared

/// The statusLine wrapper F5 installs and the usage reader F3 runs agree on the feed file (contract U2, I3.4).
@Suite struct StatusLineEndToEndTests {
    private static let payload = """
        {"session_id": "s-1", "rate_limits": {"five_hour": {"used_percentage": 37.5, "resets_at": 1764403600},
         "seven_day": {"used_percentage": 61, "resets_at": 1764900000}}}
        """

    /// Runs the installed wrapper as Claude would, with `configDir` as `CLAUDE_CONFIG_DIR` (nil: unset).
    private func runWrapper(_ home: TempHome, configDir: String?) async throws {
        let wrapper = home.root.switchboardDir.appendingPathComponent("bin/switchboard-statusline").path
        let result = try await home.runPiped(shQuoted(wrapper), input: Self.payload,
                                             env: configDir.map { ["CLAUDE_CONFIG_DIR": $0] } ?? [:])
        #expect(result.exitCode == 0)
    }

    private func expectReading(_ home: TempHome, configDir: URL, accountId: String) async throws {
        let reader = StatusLineUsageProvider(root: home.root, clock: FakeClock(Date()))
        let target = UsageTarget(accountId: accountId, configDir: configDir, pollInterval: 300)
        let snapshot = try #require(await reader.read(target), "no reading for \(configDir.path)")
        #expect(snapshot.source == .statusline)
        #expect(snapshot.status == .fresh)
        #expect(snapshot.accountId == accountId)
        #expect(snapshot.fiveHourPct == 37.5)
        #expect(snapshot.sevenDayPct == 61)
        #expect(snapshot.fiveHourResetsAt == Date(timeIntervalSince1970: 1_764_403_600))
        #expect(snapshot.sevenDayResetsAt == Date(timeIntervalSince1970: 1_764_900_000))
    }

    @Test(arguments: ["plain", "with space", "Caf\u{00E9}", "Cafe\u{0301}"])
    func aProfileFeedWrittenByTheWrapperIsReadForItsAccount(name: String) async throws {
        let home = try TempHome()
        try StatusLineFeedIntegration(root: home.root, clock: FakeClock()).install()
        let profile = home.root.profilesDir.appendingPathComponent(name).appendingPathComponent("home/")
        try Pointer(root: home.root).write(configDir: profile)
        let pointed = try String(contentsOf: home.root.pointerFile, encoding: .utf8)

        try await runWrapper(home, configDir: pointed)

        try await expectReading(home, configDir: profile, accountId: "acc-\(name)")
    }

    /// Orca injects its own `home` text, which may be composed where a Foundation file URL is decomposed.
    @Test func aComposedConfigDirSetOutsideSwitchboardIsRead() async throws {
        let home = try TempHome()
        try StatusLineFeedIntegration(root: home.root, clock: FakeClock()).install()
        let orcaHome = home.url.path + "/orca-profiles/Caf\u{00E9}/home"
        // Process hands environment values over decomposed, so the composed bytes are made by sh itself.
        let wrapper = home.root.switchboardDir.appendingPathComponent("bin/switchboard-statusline").path
        let result = try await home.runPiped(
            #"CLAUDE_CONFIG_DIR="$(printf '%s/orca-profiles/Caf\303\251/home' "$HOME")" "# + shQuoted(wrapper),
            input: Self.payload)
        #expect(result.exitCode == 0)

        try await expectReading(home, configDir: URL(fileURLWithPath: orcaHome, isDirectory: true),
                                accountId: "acc-orca")
    }

    @Test func theSystemDefaultFeedIsReadForSystemDefault() async throws {
        let home = try TempHome()
        try StatusLineFeedIntegration(root: home.root, clock: FakeClock()).install()

        try await runWrapper(home, configDir: nil)

        try await expectReading(home, configDir: home.root.claudeDefaultDir, accountId: Account.systemId)
    }
}
