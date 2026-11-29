import Foundation
import Testing
@testable import SwitchboardShared

/// Claude Code's credentials JSON with `token`, expiring 30 days after the usage fixtures' epoch.
private func credentials(_ token: String) -> Data {
    let expiry = Int(usageEpoch.addingTimeInterval(30 * 86_400).timeIntervalSince1970 * 1000)
    return Data(#"{"claudeAiOauth":{"accessToken":"\#(token)","expiresAt":\#(expiry)}}"#.utf8)
}

/// A second token-shaped fake, so a test can tell whose item a token came from.
private func otherAccessToken() -> String {
    "sk-ant-" + "oat01-" + String(repeating: "Mw3K", count: 16)
}

@Suite struct OrcaUsageProviderTests {
    @Test func anAccountGetsItsNewestStoredOrcaReading() async throws {
        let vault = try Vault.inMemory()
        try await vault.save(usageAccount("acc-1"))
        try await vault.append(reading("acc-1", source: .orca, five: 10, fetchedAt: usageEpoch))
        try await vault.append(reading("acc-1", source: .orca, five: 20, fetchedAt: usageEpoch.addingTimeInterval(60)))
        try await vault.append(reading("acc-1", source: .statusline, five: 90,
                                       fetchedAt: usageEpoch.addingTimeInterval(120)))
        let provider = OrcaUsageProvider(vault: vault)

        let snapshot = try #require(await provider.read(UsageTarget(accountId: "acc-1", configDir: nil,
                                                                    pollInterval: 300)))

        #expect(provider.source == .orca)
        #expect(snapshot.source == .orca)
        #expect(snapshot.accountId == "acc-1")
        #expect(snapshot.fiveHourPct == 20)
    }

    @Test func noStoredOrcaReadingGivesNothing() async throws {
        let vault = try Vault.inMemory()
        try await vault.save(usageAccount("acc-1"))
        try await vault.append(reading("acc-1", source: .endpoint, five: 50))
        let target = UsageTarget(accountId: "acc-1", configDir: nil, pollInterval: 300)
        #expect(await OrcaUsageProvider(vault: vault).read(target) == nil)
    }

    @Test func theMonitorDoesNotStoreAnOrcaReadingAgain() async throws {
        let vault = try Vault.inMemory()
        try await vault.save(usageAccount("acc-1"))
        try await vault.append(reading("acc-1", source: .orca, five: 30))
        let clock = FakeClock(usageEpoch)
        let monitor = UsageMonitor(vault: vault, chain: UsageSourceChain(providers: [OrcaUsageProvider(vault: vault)],
                                                                         clock: clock), thresholds: [80, 95])
        let target = UsageTarget(accountId: "acc-1", configDir: nil, pollInterval: 300)

        _ = await monitor.refresh([target])
        clock.advance(by: 3600)
        _ = await monitor.refresh([target])

        #expect(try await vault.usageHistory(accountId: "acc-1", since: .distantPast).count == 1)
    }
}

@Suite struct KeychainUsageTokenProviderTests {
    private struct Rig {
        let home: TempHome
        let keychain = FakeKeychain()
        let logs = LogSink()
        let provider: KeychainUsageTokenProvider

        init() throws {
            home = try TempHome()
            provider = KeychainUsageTokenProvider(keychain: keychain, home: home.url,
                                                  environment: ["USER": "someone"], log: logs.log)
        }

        func seed(configDir path: String, _ data: Data) {
            keychain.seed(service: ClaudeKeychainNaming.service(forConfigDir: path), account: "someone", data: data)
        }

        func seedDefault(_ data: Data) {
            keychain.seed(service: ClaudeKeychainNaming.defaultService, account: "someone", data: data)
        }

        func target(_ configDir: URL, accountId: String = "acc-1") -> UsageTarget {
            UsageTarget(accountId: accountId, configDir: configDir, pollInterval: 300)
        }
    }

    private func text(_ token: UsageToken?) -> String? {
        token?.accessToken.withData { String(data: $0, encoding: .utf8) }
    }

    @Test func aProfilesTokenComesFromItsOwnItemThroughTheRealpathAlias() async throws {
        let rig = try Rig()
        let real = try rig.home.folder("real/home")
        let link = rig.home.url.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        rig.seed(configDir: try #require(realPath(link.path)), credentials(fakeAccessToken()))
        rig.seedDefault(credentials(otherAccessToken()))

        let token = await rig.provider.token(for: rig.target(link))

        #expect(text(token) == fakeAccessToken())
        #expect(token?.expiresAt == usageEpoch.addingTimeInterval(30 * 86_400))
    }

    @Test func systemDefaultReadsTheDefaultItem() async throws {
        let rig = try Rig()
        rig.seedDefault(credentials(fakeAccessToken()))
        let token = await rig.provider.token(for: rig.target(rig.home.root.claudeDefaultDir,
                                                             accountId: Account.systemId))
        #expect(text(token) == fakeAccessToken())
    }

    @Test func aProfileWithOnlyTheDefaultItemGetsNoToken() async throws {
        let rig = try Rig()
        rig.seedDefault(credentials(fakeAccessToken()))
        let profile = try rig.home.folder("profiles/acc-1/home")

        #expect(await rig.provider.token(for: rig.target(profile)) == nil)
        #expect(!rig.keychain.recordedLookups.contains { $0.service == ClaudeKeychainNaming.defaultService })
    }

    @Test func aKeychainErrorGivesNoToken() async throws {
        let rig = try Rig()
        let profile = try rig.home.folder("profiles/acc-1/home")
        rig.seed(configDir: profile.path, credentials(fakeAccessToken()))
        rig.keychain.fail(with: -25_308)
        #expect(await rig.provider.token(for: rig.target(profile)) == nil)
    }

    @Test(arguments: ["not json", #"{"claudeAiOauth":{}}"#, #"{"other":{"accessToken":"x"}}"#])
    func anItemThatIsNotClaudesCredentialsGivesNoToken(content: String) async throws {
        let rig = try Rig()
        let profile = try rig.home.folder("profiles/acc-1/home")
        rig.seed(configDir: profile.path, Data(content.utf8))
        #expect(await rig.provider.token(for: rig.target(profile)) == nil)
    }

    @Test func theTokenIsNeverPrintedOrLogged() async throws {
        let rig = try Rig()
        let profile = try rig.home.folder("profiles/acc-1/home")
        rig.seed(configDir: profile.path, credentials(fakeAccessToken()))
        let token = try #require(await rig.provider.token(for: rig.target(profile)))
        rig.keychain.fail(with: -25_308)
        _ = await rig.provider.token(for: rig.target(profile))

        #expect(!String(describing: token).contains(fakeAccessToken()))
        #expect(!String(reflecting: token).contains(fakeAccessToken()))
        #expect(!rig.logs.lines.joined().contains(fakeAccessToken()))
    }
}

/// `UsageMonitor` over the four real sources, in the order of contract U4.1.
@Suite struct UsageFullSourceOrderTests {
    private struct Rig {
        let home: TempHome
        let vault: Vault
        let clock = FakeClock(usageEpoch)
        let keychain = FakeKeychain()
        let http = FakeHTTPClient()
        let monitor: UsageMonitor
        let target: UsageTarget

        init() async throws {
            home = try TempHome()
            vault = try Vault.inMemory()
            try await vault.save(usageAccount("acc-1"))
            let profile = try home.folder("profiles/acc-1/home")
            target = UsageTarget(accountId: "acc-1", configDir: profile, pollInterval: 300)
            keychain.seed(service: ClaudeKeychainNaming.service(forConfigDir: profile.path), account: "someone",
                          data: credentials(fakeAccessToken()))
            keychain.seed(service: ClaudeKeychainNaming.defaultService, account: "someone",
                          data: credentials(otherAccessToken()))
            let tokens = KeychainUsageTokenProvider(keychain: keychain, home: home.url,
                                                    environment: ["USER": "someone"])
            let http = self.http
            let providers: [any UsageProvider] = [
                DesktopTokenUsageProvider(),
                UsageEndpointPoller(tokens: tokens, clock: clock, makeClient: { _ in http }),
                StatusLineUsageProvider(root: home.root, clock: clock),
                OrcaUsageProvider(vault: vault)
            ]
            monitor = UsageMonitor(vault: vault, chain: UsageSourceChain(providers: providers, clock: clock),
                                   thresholds: [80, 95])
            http.respond(to: UsageEndpointPoller.endpoint,
                         with: HTTPResponse(status: 200, headers: [:], body: try usageFixture("endpoint.full.json")))
        }

        func writeFeed() throws {
            let configDir = try #require(target.configDir)
            var object = usageJSONObject(String(data: try usageFixture("statusline-feed.json"), encoding: .utf8) ?? "")
            object["configDir"] = configDir.path
            let file = StatusLineUsageProvider.fileURL(root: home.root, configDir: configDir)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: object).write(to: file)
        }

        func storedSources() async throws -> [UsageSource] {
            try await vault.usageHistory(accountId: "acc-1", since: .distantPast).map(\.source)
        }
    }

    @Test func aFreshOrcaReadingWinsWithoutARequest() async throws {
        let rig = try await Rig()
        try await rig.vault.append(reading("acc-1", source: .orca, five: 15, fetchedAt: usageEpoch))
        try rig.writeFeed()

        _ = await rig.monitor.refresh([rig.target])

        #expect(rig.http.recordedRequests.isEmpty)
        #expect(try await rig.storedSources() == [.orca])
    }

    @Test func withoutOrcaAFreshFeedWinsWithoutARequest() async throws {
        let rig = try await Rig()
        try rig.writeFeed()

        _ = await rig.monitor.refresh([rig.target])

        #expect(rig.http.recordedRequests.isEmpty)
        #expect(try await rig.storedSources() == [.statusline])
    }

    @Test func withNeitherTheEndpointIsAskedOnceWithTheAccountsOwnToken() async throws {
        let rig = try await Rig()

        _ = await rig.monitor.refresh([rig.target])

        #expect(rig.http.recordedRequests.count == 1)
        #expect(rig.http.recordedRequests.first?.headers["Authorization"] == "Bearer " + fakeAccessToken())
        #expect(try await rig.storedSources() == [.endpoint])
    }
}
