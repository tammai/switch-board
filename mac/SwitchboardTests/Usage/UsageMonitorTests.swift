import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct UsageMonitorTests {
    @Test func newReadingIsStoredOnceAndEventsAreReturned() async throws {
        let vault = try Vault.inMemory()
        try await vault.save(usageAccount("a"))
        let clock = FakeClock(usageEpoch)
        let provider = StubUsageProvider(.statusline, reading("a", five: 85, fetchedAt: usageEpoch))
        let monitor = UsageMonitor(vault: vault, chain: UsageSourceChain(providers: [provider], clock: clock),
                                   thresholds: [80, 95])
        let target = UsageTarget(accountId: "a", configDir: URL(fileURLWithPath: "/tmp/a"), pollInterval: 300)

        let events = await monitor.refresh([target])
        #expect(events.map(\.accountId) == ["a"])
        #expect(events.map(\.threshold) == [80])
        #expect(await monitor.refresh([target]).isEmpty)
        #expect(try await vault.usageHistory(accountId: "a", since: .distantPast).count == 1)

        clock.advance(by: 30)
        provider.set(reading("a", five: 86, fetchedAt: clock.now()))
        _ = await monitor.refresh([target])
        let history = try await vault.usageHistory(accountId: "a", since: .distantPast)
        #expect(history.map(\.fiveHourPct) == [85, 86])
        #expect(history.allSatisfy { $0.source == .statusline })
    }

    @Test func accountWithNoReadingStoresNothing() async throws {
        let vault = try Vault.inMemory()
        try await vault.save(usageAccount("a"))
        let monitor = UsageMonitor(vault: vault,
                                   chain: UsageSourceChain(providers: [DesktopTokenUsageProvider()],
                                                           clock: FakeClock(usageEpoch)),
                                   thresholds: [80, 95])
        let target = UsageTarget(accountId: "a", configDir: nil, pollInterval: 300)
        #expect(await monitor.refresh([target]).isEmpty)
        #expect(try await vault.usageHistory(accountId: "a", since: .distantPast).isEmpty)
    }
}

@Suite struct UsageSecretTests {
    @Test func tokenReachesNoRowNoRawTextAndNoLogLine() async throws {
        let token = fakeAccessToken()
        let rig = try PollerRig(interval: 60)
        let vault = try Vault(databaseURL: rig.home.root.databaseFile)
        try await vault.save(usageAccount("acc-1"))
        let monitor = UsageMonitor(vault: vault, chain: UsageSourceChain(providers: [rig.poller], clock: rig.clock),
                                   thresholds: [80, 95])
        let echo = Data(#"{"five_hour": {"used_percentage": 50}, "echo": "Bearer \#(token)", "t": "\#(token)"}"#.utf8)
        var readings: [UsageSnapshot] = []

        for status in [200, 401, 429, 500, 0] {
            if status == 0 {
                rig.transportFails.mutate { $0 = true }
            } else {
                rig.respond(status, body: echo, headers: ["Retry-After": "1"])
            }
            _ = await monitor.refresh([rig.target])
            if let snapshot = await rig.poller.read(rig.target) { readings.append(snapshot) }
            rig.clock.advance(by: 3600)
        }

        #expect(rig.requestCount == 5)
        for snapshot in readings {
            #expect(!(snapshot.raw ?? "").contains(token))
            #expect(!(snapshot.raw ?? "").contains(String(token.suffix(12))))
        }
        for line in rig.logs.value {
            #expect(!line.contains(token))
        }
        let stored = try await vault.usageHistory(accountId: "acc-1", since: .distantPast)
        #expect(!stored.isEmpty)
        let encoded = String(data: try JSONEncoder().encode(stored), encoding: .utf8) ?? ""
        #expect(!encoded.contains(String(token.suffix(12))))

        let folder = rig.home.root.databaseFile.deletingLastPathComponent()
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            let bytes = try Data(contentsOf: folder.appendingPathComponent(name))
            #expect(bytes.range(of: Data(token.suffix(12).utf8)) == nil, "token found in \(name)")
        }
    }

    @Test func usageTokenPrintsRedacted() {
        let token = UsageToken(accessToken: SecretValue(Data(fakeAccessToken().utf8)), expiresAt: usageEpoch)
        #expect("\(token)" == "<redacted>")
        #expect(String(reflecting: token) == "<redacted>")
        #expect(!"\(token)".contains(fakeAccessToken()))
    }
}
