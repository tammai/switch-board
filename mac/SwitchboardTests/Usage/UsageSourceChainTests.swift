import Foundation
import Testing
@testable import SwitchboardShared

private let target = UsageTarget(accountId: "acc-1", configDir: URL(fileURLWithPath: "/tmp/profile"),
                                 pollInterval: 300)

@Suite struct UsageSourceChainTests {
    @Test func providersAreAskedInSourceOrderWhateverTheirInputOrder() async throws {
        let log = LockedBox<[UsageSource]>([])
        let chain = UsageSourceChain(providers: [
            StubUsageProvider(.desktopToken, reading("acc-1", source: .desktopToken, five: 1), log: log),
            StubUsageProvider(.endpoint, reading("acc-1", source: .endpoint, five: 30), log: log),
            StubUsageProvider(.orca, nil, log: log),
            StubUsageProvider(.statusline, nil, log: log)
        ], clock: FakeClock(usageEpoch))

        let snapshot = try #require(await chain.read(target))
        #expect(log.value == [.orca, .statusline, .endpoint])
        #expect(snapshot.source == .endpoint)
        #expect(snapshot.fiveHourPct == 30)
    }

    @Test func freshStatusLineMeansTheEndpointIsNotPolled() async throws {
        let log = LockedBox<[UsageSource]>([])
        let chain = UsageSourceChain(providers: [
            StubUsageProvider(.statusline, reading("acc-1", source: .statusline, five: 12), log: log),
            StubUsageProvider(.endpoint, reading("acc-1", source: .endpoint, five: 99), log: log)
        ], clock: FakeClock(usageEpoch))

        #expect(try #require(await chain.read(target)).source == .statusline)
        #expect(log.value == [.statusline])
    }

    @Test func freshOrcaWinsOverEveryOtherSource() async throws {
        let log = LockedBox<[UsageSource]>([])
        let chain = UsageSourceChain(providers: [
            StubUsageProvider(.statusline, reading("acc-1", source: .statusline, five: 12), log: log),
            StubUsageProvider(.orca, reading("acc-1", source: .orca, five: 50), log: log)
        ], clock: FakeClock(usageEpoch))

        #expect(try #require(await chain.read(target)).source == .orca)
        #expect(log.value == [.orca])
    }

    @Test func withNothingFreshTheHighestPriorityReadingIsReturned() async throws {
        let chain = UsageSourceChain(providers: [
            StubUsageProvider(.orca, nil),
            StubUsageProvider(.endpoint, reading("acc-1", source: .endpoint, status: .rateLimited)),
            StubUsageProvider(.statusline, reading("acc-1", source: .statusline, status: .unknown)),
            DesktopTokenUsageProvider()
        ], clock: FakeClock(usageEpoch))

        let snapshot = try #require(await chain.read(target))
        #expect(snapshot.source == .statusline)
        #expect(snapshot.status == .unknown)
    }

    @Test func noReadingFromAnySourceGivesNone() async throws {
        let chain = UsageSourceChain(providers: [StubUsageProvider(.orca, nil), DesktopTokenUsageProvider()],
                                     clock: FakeClock(usageEpoch))
        #expect(await chain.read(target) == nil)
    }

    @Test func desktopTokenStubGivesNoReading() async {
        #expect(await DesktopTokenUsageProvider().read(target) == nil)
        #expect(DesktopTokenUsageProvider().source == .desktopToken)
    }
}

@Suite struct UsageStalenessTests {
    @Test func freshReadingTurnsStaleAfterTwoIntervals() {
        let snapshot = reading("acc-1", five: 10, fetchedAt: usageEpoch)
        #expect(UsageStaleness.status(of: snapshot, now: usageEpoch.addingTimeInterval(600), interval: 300) == .fresh)
        #expect(UsageStaleness.status(of: snapshot, now: usageEpoch.addingTimeInterval(601), interval: 300) == .stale)
    }

    @Test(arguments: [UsageStatus.unknown, .authError, .rateLimited])
    func otherStatusesAreKept(_ status: UsageStatus) {
        let snapshot = reading("acc-1", status: status, fetchedAt: usageEpoch)
        #expect(UsageStaleness.status(of: snapshot, now: usageEpoch.addingTimeInterval(9999), interval: 300) == status)
    }

    @Test func intervalComesFromSettings() {
        var settings = AppSettings()
        #expect(UsageTarget.pollInterval(settings: settings, sessionsRunning: true) == 300)
        #expect(UsageTarget.pollInterval(settings: settings, sessionsRunning: false) == 1800)
        settings.endpointPollActiveMin = 2
        settings.endpointPollInactiveMin = 45
        #expect(UsageTarget.pollInterval(settings: settings, sessionsRunning: true) == 120)
        #expect(UsageTarget.pollInterval(settings: settings, sessionsRunning: false) == 2700)
    }

    @Test(arguments: [0, -3])
    func intervalIsAtLeastOneMinute(_ minutes: Int) {
        var settings = AppSettings()
        settings.endpointPollActiveMin = minutes
        settings.endpointPollInactiveMin = minutes
        #expect(UsageTarget.pollInterval(settings: settings, sessionsRunning: true) == 60)
        #expect(UsageTarget.pollInterval(settings: settings, sessionsRunning: false) == 60)
    }

    @Test func staleStatusLineLetsTheChainGoOnToTheEndpoint() async throws {
        let clock = FakeClock(usageEpoch.addingTimeInterval(601))
        let log = LockedBox<[UsageSource]>([])
        let old = reading("acc-1", source: .statusline, five: 12, fetchedAt: usageEpoch)
        let endpoint = StubUsageProvider(.endpoint, reading("acc-1", source: .endpoint, five: 40,
                                                            fetchedAt: clock.now()), log: log)
        let chain = UsageSourceChain(providers: [StubUsageProvider(.statusline, old, log: log), endpoint],
                                     clock: clock)

        #expect(try #require(await chain.read(target)).source == .endpoint)
        #expect(log.value == [.statusline, .endpoint])

        endpoint.set(nil)
        let fallback = try #require(await chain.read(target))
        #expect(fallback.source == .statusline)
        #expect(fallback.status == .stale)
        #expect(fallback.fiveHourPct == 12)
    }
}
