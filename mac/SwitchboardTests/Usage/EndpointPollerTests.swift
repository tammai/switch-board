import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct EndpointPollerTests {
    @Test func unexpiredTokenSendsOneGetWithTheDocumentedHeaders() async throws {
        let rig = try PollerRig()
        rig.respond(200, body: try usageFixture("endpoint.full.json"))
        let snapshot = try #require(await rig.poller.read(rig.target))

        let request = try #require(rig.http.recordedRequests.first)
        #expect(rig.requestCount == 1)
        #expect(request.url.absoluteString == "https://api.anthropic.com/api/oauth/usage")
        #expect(request.method == "GET")
        #expect(request.timeout == 10)
        #expect(request.headers == [
            "Authorization": "Bearer " + fakeAccessToken(),
            "anthropic-beta": "oauth-2025-04-20",
            "User-Agent": "claude-code/\(UsageEndpointPoller.claudeCodeVersion)"
        ])
        #expect(snapshot.source == .endpoint)
        #expect(snapshot.status == .fresh)
        #expect(snapshot.fiveHourPct == 72.5)
        #expect(snapshot.fetchedAt == usageEpoch)
    }

    @Test func pollsAgainOnlyAfterThePollInterval() async throws {
        let rig = try PollerRig(interval: 300)
        rig.respond(200, body: try usageFixture("endpoint.full.json"))
        _ = await rig.poller.read(rig.target)
        let cached = await rig.poller.read(rig.target)
        #expect(rig.requestCount == 1)
        #expect(cached?.fiveHourPct == 72.5)

        rig.clock.advance(by: 299)
        _ = await rig.poller.read(rig.target)
        #expect(rig.requestCount == 1)

        rig.clock.advance(by: 1)
        _ = await rig.poller.read(rig.target)
        #expect(rig.requestCount == 2)
    }

    @Test func noTokenSendsNothingAndIsUnknown() async throws {
        let rig = try PollerRig(token: nil)
        rig.respond(200, body: try usageFixture("endpoint.full.json"))
        let snapshot = try #require(await rig.poller.read(rig.target))
        #expect(rig.requestCount == 0)
        #expect(snapshot.status == .unknown)
        #expect(snapshot.source == .endpoint)
        #expect(snapshot.fiveHourPct == nil)
    }

    @Test(arguments: [-1.0, 0.0])
    func expiredTokenSendsNothingAndIsUnknown(_ offset: Double) async throws {
        let token = UsageToken(accessToken: SecretValue(Data(fakeAccessToken().utf8)),
                               expiresAt: usageEpoch.addingTimeInterval(offset))
        let rig = try PollerRig(token: token)
        rig.respond(200, body: try usageFixture("endpoint.full.json"))
        let snapshot = try #require(await rig.poller.read(rig.target))
        #expect(rig.requestCount == 0)
        #expect(snapshot.status == .unknown)
        #expect(snapshot.fiveHourPct == nil)
    }

    @Test func tokenWithoutExpirySendsNothing() async throws {
        let rig = try PollerRig(token: UsageToken(accessToken: SecretValue(Data(fakeAccessToken().utf8)),
                                                  expiresAt: nil))
        rig.respond(200, body: try usageFixture("endpoint.full.json"))
        let snapshot = try #require(await rig.poller.read(rig.target))
        #expect(rig.requestCount == 0)
        #expect(snapshot.status == .unknown)
    }

    @Test func accountWithoutConfigDirIsNotPolled() async throws {
        let rig = try PollerRig()
        rig.respond(200, body: try usageFixture("endpoint.full.json"))
        let target = UsageTarget(accountId: "desktop-only", configDir: nil, pollInterval: 300)
        #expect(await rig.poller.read(target) == nil)
        #expect(rig.requestCount == 0)
    }

    @Test func claudeCredentialsGiveTokenAndExpiry() throws {
        let json = #"{"claudeAiOauth": {"accessToken": "\#(fakeAccessToken())", "expiresAt": 1764403600000}}"#
        let token = try #require(UsageToken.claudeCredentials(SecretValue(Data(json.utf8))))
        #expect(token.expiresAt == usageEpoch.addingTimeInterval(3600))
        #expect(token.accessToken.withData { String(data: $0, encoding: .utf8) } == fakeAccessToken())
    }

    @Test(arguments: [
        "not json",
        #"{"claudeAiOauth": {"expiresAt": 1764403600000}}"#,
        #"{"claudeAiOauth": {"accessToken": "", "expiresAt": 1764403600000}}"#,
        #"{"claudeAiOauth": {"accessToken": 12}}"#,
        #"{"accessToken": "abc"}"#
    ])
    func unreadableCredentialsGiveNoToken(_ json: String) {
        #expect(UsageToken.claudeCredentials(SecretValue(Data(json.utf8))) == nil)
    }

    @Test func credentialsWithoutExpiryGiveATokenThatIsNeverUsed() throws {
        let json = #"{"claudeAiOauth": {"accessToken": "abc"}}"#
        let token = try #require(UsageToken.claudeCredentials(SecretValue(Data(json.utf8))))
        #expect(token.expiresAt == nil)
    }
}

@Suite struct EndpointBackoffTests {
    private func successThen429(_ rig: PollerRig, headers: [String: String]) async throws -> UsageSnapshot {
        rig.respond(200, body: try usageFixture("endpoint.full.json"))
        _ = await rig.poller.read(rig.target)
        rig.clock.advance(by: 60)
        rig.respond(429, headers: headers)
        return try #require(await rig.poller.read(rig.target))
    }

    @Test func retryAfterSecondsIsHonoured() async throws {
        let rig = try PollerRig(interval: 60)
        let limited = try await successThen429(rig, headers: ["Retry-After": "120"])
        #expect(rig.requestCount == 2)
        #expect(limited.status == .rateLimited)
        #expect(limited.fiveHourPct == 72.5)
        #expect(limited.fetchedAt == usageEpoch)

        rig.clock.advance(by: 119)
        let waiting = try #require(await rig.poller.read(rig.target))
        #expect(rig.requestCount == 2)
        #expect(waiting.status == .rateLimited)
        #expect(waiting.fiveHourPct == 72.5)

        rig.clock.advance(by: 1)
        _ = await rig.poller.read(rig.target)
        #expect(rig.requestCount == 3)
    }

    @Test func retryAfterHTTPDateIsHonoured() async throws {
        let rig = try PollerRig(interval: 60)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        let until = usageEpoch.addingTimeInterval(60 + 600)
        _ = try await successThen429(rig, headers: ["retry-after": formatter.string(from: until)])

        rig.clock.advance(by: 599)
        _ = await rig.poller.read(rig.target)
        #expect(rig.requestCount == 2)
        rig.clock.advance(by: 1)
        _ = await rig.poller.read(rig.target)
        #expect(rig.requestCount == 3)
    }

    @Test func withoutRetryAfterBacksOffOneTwoFourUpToThirtyMinutes() async throws {
        let rig = try PollerRig(interval: 60)
        rig.respond(429)
        var sent = 0
        for minutes in [1, 2, 4, 8, 16, 30, 30] {
            let snapshot = try #require(await rig.poller.read(rig.target))
            sent += 1
            #expect(rig.requestCount == sent, "request after a \(minutes) min wait")
            #expect(snapshot.status == .rateLimited)
            #expect(snapshot.fiveHourPct == nil)

            rig.clock.advance(by: Double(minutes * 60) - 1)
            _ = await rig.poller.read(rig.target)
            #expect(rig.requestCount == sent, "no request before \(minutes) min")
            rig.clock.advance(by: 1)
        }
    }

    @Test(arguments: ["soon", "-5", ""])
    func unreadableRetryAfterFallsBackToBackoff(_ value: String) async throws {
        let rig = try PollerRig(interval: 60)
        rig.respond(429, headers: ["Retry-After": value])
        _ = await rig.poller.read(rig.target)
        rig.clock.advance(by: 59)
        _ = await rig.poller.read(rig.target)
        #expect(rig.requestCount == 1)
        rig.clock.advance(by: 1)
        _ = await rig.poller.read(rig.target)
        #expect(rig.requestCount == 2)
    }

    @Test func successResetsTheBackoff() async throws {
        let rig = try PollerRig(interval: 60)
        rig.respond(429)
        _ = await rig.poller.read(rig.target)
        rig.clock.advance(by: 60)
        _ = await rig.poller.read(rig.target)
        rig.clock.advance(by: 120)
        rig.respond(200, body: try usageFixture("endpoint.full.json"))
        #expect(try #require(await rig.poller.read(rig.target)).status == .fresh)
        #expect(rig.requestCount == 3)

        rig.clock.advance(by: 60)
        rig.respond(429)
        _ = await rig.poller.read(rig.target)
        #expect(rig.requestCount == 4)
        rig.clock.advance(by: 60)
        _ = await rig.poller.read(rig.target)
        #expect(rig.requestCount == 5)
    }
}

@Suite struct EndpointErrorTests {
    @Test func unauthorizedIsAuthErrorWithoutRetryWithinTheInterval() async throws {
        let rig = try PollerRig(interval: 300)
        rig.respond(401)
        let snapshot = try #require(await rig.poller.read(rig.target))
        #expect(snapshot.status == .authError)
        #expect(snapshot.fiveHourPct == nil)
        #expect(snapshot.sevenDayPct == nil)

        rig.clock.advance(by: 299)
        #expect(try #require(await rig.poller.read(rig.target)).status == .authError)
        #expect(rig.requestCount == 1)

        rig.clock.advance(by: 1)
        _ = await rig.poller.read(rig.target)
        #expect(rig.requestCount == 2)
    }

    @Test(arguments: [500, 403, 404, 503])
    func otherStatusIsUnknown(_ status: Int) async throws {
        let rig = try PollerRig()
        rig.respond(status, body: try usageFixture("endpoint.full.json"))
        let snapshot = try #require(await rig.poller.read(rig.target))
        #expect(snapshot.status == .unknown)
        #expect(snapshot.fiveHourPct == nil)
    }

    @Test func transportErrorIsUnknown() async throws {
        let rig = try PollerRig()
        let snapshot = try #require(await rig.poller.read(rig.target))
        #expect(rig.requestCount == 1)
        #expect(snapshot.status == .unknown)
        #expect(snapshot.fiveHourPct == nil)
    }

    @Test func reshapedBodyOnSuccessIsUnknown() async throws {
        let rig = try PollerRig()
        rig.respond(200, body: try usageFixture("endpoint.error-body.json"))
        #expect(try #require(await rig.poller.read(rig.target)).status == .unknown)
    }
}

@Suite struct EndpointProxyTests {
    private func proxyUsed(settings: String?) async throws -> URL? {
        let rig = try PollerRig()
        if let settings {
            let configDir = try #require(rig.target.configDir)
            try Data(settings.utf8).write(to: configDir.appendingPathComponent("settings.json"))
        }
        rig.respond(200, body: try usageFixture("endpoint.full.json"))
        _ = await rig.poller.read(rig.target)
        #expect(rig.proxies.value.count == 1)
        return rig.proxies.value.first ?? nil
    }

    @Test func httpsProxyFromProfileSettingsIsUsed() async throws {
        let proxy = try await proxyUsed(settings: #"{"env": {"HTTPS_PROXY": "http://proxy.example:3128"}}"#)
        #expect(proxy == URL(string: "http://proxy.example:3128"))
    }

    @Test func variablesAreTriedInOrder() async throws {
        let both = #"{"env": {"HTTP_PROXY": "http://second.example:8080", "HTTPS_PROXY": "https://first.example:443"}}"#
        #expect(try await proxyUsed(settings: both) == URL(string: "https://first.example:443"))
        let lower = #"{"env": {"https_proxy": "http://lower.example:1", "HTTP_PROXY": "http://upper.example:2"}}"#
        #expect(try await proxyUsed(settings: lower) == URL(string: "http://lower.example:1"))
        let invalidFirst = #"{"env": {"HTTPS_PROXY": "not a url", "http_proxy": "http://last.example:3"}}"#
        #expect(try await proxyUsed(settings: invalidFirst) == URL(string: "http://last.example:3"))
    }

    @Test(arguments: [
        nil,
        "{ not json",
        #"{"env": "HTTPS_PROXY=http://proxy.example"}"#,
        #"{"env": {"HTTPS_PROXY": "socks5://proxy.example:1080"}}"#,
        #"{"env": {"HTTPS_PROXY": "http://"}}"#,
        #"{"env": {"HTTPS_PROXY": 3128}}"#,
        #"{"other": true}"#
    ] as [String?])
    func noUsableProxyMeansDirect(_ settings: String?) async throws {
        #expect(try await proxyUsed(settings: settings) == nil)
    }
}
