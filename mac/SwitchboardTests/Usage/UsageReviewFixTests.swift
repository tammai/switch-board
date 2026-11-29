import Darwin
import Foundation
import Testing
@testable import SwitchboardShared

private func monitorRig(_ provider: any UsageProvider..., clock: FakeClock = FakeClock(usageEpoch))
    async throws -> (Vault, UsageMonitor) {
    let vault = try Vault.inMemory()
    try await vault.save(usageAccount("a"))
    return (vault, UsageMonitor(vault: vault, chain: UsageSourceChain(providers: provider, clock: clock),
                                thresholds: [80, 95]))
}

/// A token provider that suspends before answering, so two reads interleave.
private struct SuspendingUsageTokens: UsageTokenProvider {
    func token(for target: UsageTarget) async -> UsageToken? {
        try? await Task.sleep(nanoseconds: 20_000_000)
        return UsageToken(accessToken: SecretValue(Data(fakeAccessToken().utf8)),
                          expiresAt: usageEpoch.addingTimeInterval(86_400))
    }
}

private let targetA = UsageTarget(accountId: "a", configDir: URL(fileURLWithPath: "/tmp/a"), pollInterval: 300)

private func storedCount(_ vault: Vault) async throws -> Int {
    try await vault.usageHistory(accountId: "a", since: .distantPast).count
}

@Suite struct UsageStoreOnceTests {
    @Test func subMillisecondReadingIsStoredOnce() async throws {
        let when = usageEpoch.addingTimeInterval(0.000_456_7)
        let provider = StubUsageProvider(.statusline, reading("a", five: 10, fetchedAt: when))
        let (vault, monitor) = try await monitorRig(provider)
        for _ in 0..<3 { _ = await monitor.refresh([targetA]) }
        #expect(try await storedCount(vault) == 1)
    }

    @Test func storeOnceSurvivesARestart() async throws {
        let when = usageEpoch.addingTimeInterval(0.000_456_7)
        let provider = StubUsageProvider(.statusline, reading("a", five: 10, fetchedAt: when))
        let (vault, first) = try await monitorRig(provider)
        _ = await first.refresh([targetA])
        let second = UsageMonitor(vault: vault, chain: UsageSourceChain(providers: [provider],
                                                                        clock: FakeClock(usageEpoch)),
                                  thresholds: [80, 95])
        _ = await second.refresh([targetA])
        #expect(try await storedCount(vault) == 1)
    }

    @Test func restartSeedsEverySourceNotOnlyTheNewest() async throws {
        let older = reading("a", source: .endpoint, five: 20, status: .stale, fetchedAt: usageEpoch)
        let newer = reading("a", source: .statusline, five: 10, status: .stale,
                            fetchedAt: usageEpoch.addingTimeInterval(60))
        let endpoint = StubUsageProvider(.endpoint, older)
        let feed = StubUsageProvider(.statusline, nil)
        let clock = FakeClock(usageEpoch.addingTimeInterval(10_000))
        let (vault, first) = try await monitorRig(feed, endpoint, clock: clock)
        _ = await first.refresh([targetA])
        feed.set(newer)
        _ = await first.refresh([targetA])
        #expect(try await storedCount(vault) == 2)

        feed.set(nil)
        let second = UsageMonitor(vault: vault, chain: UsageSourceChain(providers: [feed, endpoint], clock: clock),
                                  thresholds: [80, 95])
        _ = await second.refresh([targetA])
        #expect(try await storedCount(vault) == 2)
    }

    @Test func alternatingSourcesStoreEachReadingOnce() async throws {
        let clock = FakeClock(usageEpoch.addingTimeInterval(601))
        let feed = StubUsageProvider(.statusline, reading("a", source: .statusline, five: 10, fetchedAt: usageEpoch))
        let endpoint = StubUsageProvider(.endpoint, reading("a", source: .endpoint, five: 20, fetchedAt: clock.now()))
        let (vault, monitor) = try await monitorRig(feed, endpoint, clock: clock)
        for round in 0..<4 {
            endpoint.set(round.isMultiple(of: 2)
                ? reading("a", source: .endpoint, five: 20, fetchedAt: usageEpoch.addingTimeInterval(601))
                : nil)
            _ = await monitor.refresh([targetA])
        }
        #expect(try await storedCount(vault) == 2)
    }

    @Test func unknownReadingsWithNewTimesAreStoredOnce() async throws {
        let clock = FakeClock(usageEpoch)
        let provider = StubUsageProvider(.statusline, nil)
        let (vault, monitor) = try await monitorRig(provider, clock: clock)
        for _ in 0..<3 {
            provider.set(.unknown(accountId: "a", source: .statusline, fetchedAt: clock.now()))
            _ = await monitor.refresh([targetA])
            clock.advance(by: 30)
        }
        #expect(try await storedCount(vault) == 1)
        provider.set(reading("a", five: 10, fetchedAt: clock.now()))
        _ = await monitor.refresh([targetA])
        #expect(try await storedCount(vault) == 2)
    }

    @Test func statusChangeOfTheSameReadingIsStored() async throws {
        let provider = StubUsageProvider(.endpoint, reading("a", source: .endpoint, five: 10))
        let (vault, monitor) = try await monitorRig(provider)
        _ = await monitor.refresh([targetA])
        provider.set(reading("a", source: .endpoint, five: 10, status: .rateLimited))
        _ = await monitor.refresh([targetA])
        _ = await monitor.refresh([targetA])
        let history = try await vault.usageHistory(accountId: "a", since: .distantPast)
        #expect(history.map(\.status) == [.fresh, .rateLimited])
    }

    @Test func concurrentRefreshesStoreOnce() async throws {
        let (vault, monitor) = try await monitorRig(StubUsageProvider(.statusline, reading("a", five: 10)))
        async let first = monitor.refresh([targetA])
        async let second = monitor.refresh([targetA])
        let events = await first + second
        #expect(events.isEmpty)
        #expect(try await storedCount(vault) == 1)
    }
}

@Suite struct EndpointHardeningTests {
    @Test func hugeRetryAfterNeitherCrashesNorBlocksForMoreThanADay() async throws {
        let rig = try PollerRig(interval: 60)
        rig.respond(429, headers: ["Retry-After": String(repeating: "9", count: 400)])
        #expect(try #require(await rig.poller.read(rig.target)).status == .rateLimited)
        rig.clock.advance(by: 86_399)
        _ = await rig.poller.read(rig.target)
        #expect(rig.requestCount == 1)
        rig.clock.advance(by: 1)
        _ = await rig.poller.read(rig.target)
        #expect(rig.requestCount == 2)
    }

    @Test func redirectIsUnknown() async throws {
        let rig = try PollerRig()
        rig.respond(302, body: try usageFixture("endpoint.full.json"),
                    headers: ["Location": "https://elsewhere.example/usage"])
        let snapshot = try #require(await rig.poller.read(rig.target))
        #expect(snapshot.status == .unknown)
        #expect(snapshot.fiveHourPct == nil)
    }

    @Test func tokenThatIsNotUTF8SendsNothing() async throws {
        let rig = try PollerRig(token: UsageToken(accessToken: SecretValue(Data([0xFF, 0xFE, 0xFD])),
                                                  expiresAt: usageEpoch.addingTimeInterval(3600)))
        rig.respond(200, body: try usageFixture("endpoint.full.json"))
        let snapshot = try #require(await rig.poller.read(rig.target))
        #expect(rig.requestCount == 0)
        #expect(snapshot.status == .unknown)
    }

    @Test func concurrentReadsSendOneRequest() async throws {
        let rig = try PollerRig()
        rig.respond(200, body: try usageFixture("endpoint.full.json"))
        let poller = UsageEndpointPoller(tokens: SuspendingUsageTokens(), clock: rig.clock,
                                         makeClient: { _ in rig.http })
        async let first = poller.read(rig.target)
        async let second = poller.read(rig.target)
        _ = await (first, second)
        #expect(rig.requestCount == 1)
    }

    @Test func rawTextIsValidJSONOrNone() throws {
        #expect(UsageSnapshot.rawText(Data("not json at all".utf8)) == nil)
        let plain = #"{"five_hour":{"used_percentage":5}}"#
        #expect(UsageSnapshot.rawText(Data(plain.utf8)) == plain)
        let cut = #"{"a": 1, "access_token": "\#(fakeAccessToken())", "b": 2}"#
        let text = try #require(UsageSnapshot.rawText(Data(cut.utf8)))
        #expect((try? JSONSerialization.jsonObject(with: Data(text.utf8))) != nil)
        #expect(!text.contains(String(fakeAccessToken().suffix(12))))
    }

    @Test func clientIsReusedForTheSameProxy() async throws {
        let rig = try PollerRig(interval: 60)
        rig.respond(200, body: try usageFixture("endpoint.full.json"))
        _ = await rig.poller.read(rig.target)
        rig.clock.advance(by: 60)
        _ = await rig.poller.read(rig.target)
        #expect(rig.requestCount == 2)
        #expect(rig.proxies.value.count == 1)
    }

    @Test func oversizedBodyStillParsesButKeepsNoRaw() {
        let padding = String(repeating: "x", count: 20_000)
        let body = #"{"five_hour": {"used_percentage": 5}, "pad": "\#(padding)"}"#
        let snapshot = EndpointUsageParser.snapshot(body: Data(body.utf8), accountId: "a", fetchedAt: usageEpoch)
        #expect(snapshot.status == .fresh)
        #expect(snapshot.fiveHourPct == 5)
        #expect(snapshot.raw == nil)
    }
}

@Suite struct ProxyHTTPClientTests {
    @Test func redirectsAreRefused() async throws {
        let session = URLSession(configuration: .ephemeral)
        let task = session.dataTask(with: UsageEndpointPoller.endpoint)
        let response = try #require(HTTPURLResponse(url: UsageEndpointPoller.endpoint, statusCode: 302,
                                                    httpVersion: nil, headerFields: nil))
        let next = URLRequest(url: try #require(URL(string: "https://elsewhere.example/")))
        let followed = await RedirectRefusal().urlSession(session, task: task, willPerformHTTPRedirection: response,
                                                          newRequest: next)
        #expect(followed == nil)
        session.invalidateAndCancel()
    }

    @Test func proxyNamesHostAndPortForHTTPAndHTTPS() throws {
        let explicit = ProxyHTTPClient.configuration(proxy: URL(string: "http://proxy.example:3128"))
            .connectionProxyDictionary ?? [:]
        #expect(explicit[kCFNetworkProxiesHTTPSProxy as String] as? String == "proxy.example")
        #expect(explicit[kCFNetworkProxiesHTTPSPort as String] as? Int == 3128)
        #expect(explicit[kCFNetworkProxiesHTTPProxy as String] as? String == "proxy.example")
        #expect(explicit[kCFNetworkProxiesHTTPPort as String] as? Int == 3128)

        let defaulted = ProxyHTTPClient.configuration(proxy: URL(string: "https://proxy.example"))
            .connectionProxyDictionary ?? [:]
        #expect(defaulted[kCFNetworkProxiesHTTPSPort as String] as? Int == 443)
        #expect(ProxyHTTPClient.configuration(proxy: URL(string: "http://proxy.example"))
            .connectionProxyDictionary?[kCFNetworkProxiesHTTPSPort as String] as? Int == 80)
    }

    @Test func noProxyMeansNoProxySettings() {
        #expect(ProxyHTTPClient.configuration(proxy: nil).connectionProxyDictionary == nil)
    }
}

@Suite struct StatusLineFeedHardeningTests {
    private struct Rig {
        let home: TempHome
        let feed: StatusLineUsageProvider
        let target: UsageTarget
        let file: URL
    }

    private func rig() throws -> Rig {
        let home = try TempHome()
        let configDir = home.url.appendingPathComponent("profile/home", isDirectory: true)
        let file = StatusLineUsageProvider.fileURL(root: home.root, configDir: configDir)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        return Rig(home: home, feed: StatusLineUsageProvider(root: home.root, clock: FakeClock(usageEpoch)),
                   target: UsageTarget(accountId: "a", configDir: configDir, pollInterval: 300), file: file)
    }

    @Test func pipeAtTheFeedPathIsUnknownWithoutBlocking() async throws {
        let rig = try rig()
        #expect(mkfifo(rig.file.path, 0o600) == 0)
        let snapshot = try #require(await rig.feed.read(rig.target))
        #expect(snapshot.status == .unknown)
    }

    @Test func feedRawTextIsRedacted() async throws {
        let rig = try rig()
        let target = rig.target
        let token = fakeAccessToken()
        let object: [String: Any] = [
            "version": 1, "configDir": try #require(target.configDir).path,
            "writtenAt": usageEpoch.timeIntervalSince1970,
            "rate_limits": ["five_hour": ["used_percentage": 10], "note": token]
        ]
        try JSONSerialization.data(withJSONObject: object).write(to: rig.file)
        let snapshot = try #require(await rig.feed.read(target))
        #expect(snapshot.status == .fresh)
        #expect(!(snapshot.raw ?? "").contains(String(token.suffix(12))))
    }
}
