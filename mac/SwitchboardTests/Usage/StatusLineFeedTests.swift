import CryptoKit
import Foundation
import Testing
@testable import SwitchboardShared

private struct FeedRig {
    let home: TempHome
    let clock = FakeClock(usageEpoch)
    let configDir: URL
    let feed: StatusLineUsageProvider

    init() throws {
        home = try TempHome()
        configDir = home.url.appendingPathComponent(
            "Library/Application Support/Switchboard/claude-profiles/acc-1/home", isDirectory: true)
        feed = StatusLineUsageProvider(root: home.root, clock: clock)
    }

    var target: UsageTarget { UsageTarget(accountId: "acc-1", configDir: configDir, pollInterval: 300) }

    /// Writes the feed fixture for `forDir`, with `edit` applied to its object.
    func writeFixture(forDir: URL? = nil, _ edit: (inout [String: Any]) -> Void = { _ in }) throws {
        var object = usageJSONObject(String(data: try usageFixture("statusline-feed.json"), encoding: .utf8) ?? "")
        object["configDir"] = (forDir ?? configDir).path
        edit(&object)
        try write(JSONSerialization.data(withJSONObject: object), forDir: forDir ?? configDir)
    }

    func write(_ data: Data, forDir: URL) throws {
        let file = StatusLineUsageProvider.fileURL(root: home.root, configDir: forDir)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }
}

@Suite struct StatusLineFeedTests {
    @Test func feedFileGivesAStatusLineReading() async throws {
        let rig = try FeedRig()
        try rig.writeFixture()
        let snapshot = try #require(await rig.feed.read(rig.target))
        #expect(snapshot.source == .statusline)
        #expect(snapshot.status == .fresh)
        #expect(snapshot.accountId == "acc-1")
        #expect(snapshot.fiveHourPct == 23.5)
        #expect(snapshot.fiveHourResetsAt == fiveHourReset)
        #expect(snapshot.sevenDayPct == 41)
        #expect(snapshot.sevenDayResetsAt == sevenDayReset)
        #expect(snapshot.fetchedAt == usageEpoch)
    }

    @Test func fileNameIsSixteenHexOfTheNFCPathHash() throws {
        let rig = try FeedRig()
        let path = rig.configDir.path.precomposedStringWithCanonicalMapping
        let digest = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        let expected = rig.home.root.switchboardDir
            .appendingPathComponent("usage/\(digest.prefix(16)).json")
        #expect(StatusLineUsageProvider.fileURL(root: rig.home.root, configDir: rig.configDir).path == expected.path)
    }

    @Test func pathSpellingsHashTheSame() throws {
        let home = try TempHome()
        let plain = URL(fileURLWithPath: home.url.path + "/Caf\u{00E9}/home")
        let spellings = [
            URL(fileURLWithPath: home.url.path + "/Caf\u{00E9}/home/"),
            URL(fileURLWithPath: home.url.path + "/Cafe\u{0301}/home"),
            URL(fileURLWithPath: home.url.path + "/Caf\u{00E9}/./x/../home")
        ]
        let expected = StatusLineUsageProvider.fileURL(root: home.root, configDir: plain)
        for spelling in spellings {
            #expect(StatusLineUsageProvider.fileURL(root: home.root, configDir: spelling) == expected)
        }
    }

    @Test func missingFileGivesNoReading() async throws {
        let rig = try FeedRig()
        #expect(await rig.feed.read(rig.target) == nil)
    }

    @Test func fileForAnotherConfigDirGivesNoReading() async throws {
        let rig = try FeedRig()
        try rig.writeFixture { $0["configDir"] = "/somewhere/else" }
        #expect(await rig.feed.read(rig.target) == nil)
    }

    @Test func accountWithoutConfigDirGivesNoReading() async throws {
        let rig = try FeedRig()
        try rig.writeFixture()
        #expect(await rig.feed.read(UsageTarget(accountId: "acc-1", configDir: nil, pollInterval: 300)) == nil)
    }

    @Test func malformedFileIsUnknown() async throws {
        let rig = try FeedRig()
        try rig.write(Data("{\"version\": 1, \"configDir\": ".utf8), forDir: rig.configDir)
        let snapshot = try #require(await rig.feed.read(rig.target))
        #expect(snapshot.status == .unknown)
        #expect(snapshot.source == .statusline)
        #expect(snapshot.fiveHourPct == nil)
        #expect(snapshot.sevenDayPct == nil)
    }

    @Test func unknownVersionIsUnknown() async throws {
        let rig = try FeedRig()
        try rig.writeFixture { $0["version"] = 2 }
        let snapshot = try #require(await rig.feed.read(rig.target))
        #expect(snapshot.status == .unknown)
        #expect(snapshot.fiveHourPct == nil)
    }

    @Test func missingWrittenAtIsUnknown() async throws {
        let rig = try FeedRig()
        try rig.writeFixture { $0["writtenAt"] = nil }
        let snapshot = try #require(await rig.feed.read(rig.target))
        #expect(snapshot.status == .unknown)
    }

    @Test func noValidFigureIsUnknown() async throws {
        let rig = try FeedRig()
        try rig.writeFixture { $0["rate_limits"] = ["five_hour": ["used_percentage": "lots"]] }
        let snapshot = try #require(await rig.feed.read(rig.target))
        #expect(snapshot.status == .unknown)
        #expect(snapshot.fiveHourPct == nil)
    }

    @Test func writtenAtMoreThanFiveMinutesAheadIsUnknown() async throws {
        let rig = try FeedRig()
        try rig.writeFixture { $0["writtenAt"] = usageEpoch.timeIntervalSince1970 + 301 }
        #expect(try #require(await rig.feed.read(rig.target)).status == .unknown)
        try rig.writeFixture { $0["writtenAt"] = usageEpoch.timeIntervalSince1970 + 299 }
        #expect(try #require(await rig.feed.read(rig.target)).status == .fresh)
    }
}
