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

/// One key for the feed file, shared by the wrapper's installer and the reader (contract U2.1, I3.4).
@Suite struct StatusLineFeedKeyTests {
    private func digest16(_ path: String) -> String {
        String(SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined().prefix(16))
    }

    @Test func keyIsTheHashOfThePathBytesWithTrailingSlashesRemovedAndNothingElse() throws {
        let home = try TempHome()
        let decomposed = home.url.path + "/Cafe\u{0301}/home"
        let file = StatusLineFeed.feedFile(configDirPath: decomposed + "//", root: home.root)
        #expect(file.lastPathComponent == digest16(decomposed) + ".json")
        #expect(file.deletingLastPathComponent().path == home.root.switchboardDir.appendingPathComponent("usage").path)
        let composed = StatusLineFeed.feedFile(configDirPath: home.url.path + "/Caf\u{00E9}/home", root: home.root)
        #expect(composed != file)
    }

    @Test func theReaderLooksUpTheSharedKeyOfBothUnicodeForms() throws {
        let home = try TempHome()
        let composed = home.url.path + "/Caf\u{00E9}/home"
        let decomposed = home.url.path + "/Cafe\u{0301}/home"
        let both = [StatusLineFeed.feedFile(configDirPath: composed, root: home.root),
                    StatusLineFeed.feedFile(configDirPath: decomposed, root: home.root)]
        for path in [composed, decomposed] {
            let files = StatusLineUsageProvider.fileURLs(root: home.root, configDir: URL(fileURLWithPath: path))
            #expect(Set(files) == Set(both))
            let first = StatusLineUsageProvider.fileURL(root: home.root, configDir: URL(fileURLWithPath: path))
            #expect(files.first == first)
        }
        let plain = home.url.path + "/with space/home"
        #expect(StatusLineUsageProvider.fileURLs(root: home.root, configDir: URL(fileURLWithPath: plain))
            == [StatusLineFeed.feedFile(configDirPath: plain, root: home.root)])
    }

    @Test func targetSpellingsWithASlashOrDotSegmentsReachTheSameFile() throws {
        let home = try TempHome()
        let plain = URL(fileURLWithPath: home.url.path + "/Caf\u{00E9}/home")
        let expected = StatusLineUsageProvider.fileURL(root: home.root, configDir: plain)
        for spelling in [home.url.path + "/Caf\u{00E9}/home/", home.url.path + "/Caf\u{00E9}/./x/../home"] {
            #expect(StatusLineUsageProvider.fileURL(root: home.root, configDir: URL(fileURLWithPath: spelling))
                == expected)
        }
    }

    /// The wrapper keys on whichever form Claude got; the account's path may be stored in the other.
    @Test(arguments: [("Caf\u{00E9}", "Cafe\u{0301}"), ("Cafe\u{0301}", "Caf\u{00E9}"),
                      ("Caf\u{00E9}", "Caf\u{00E9}"), ("Cafe\u{0301}", "Cafe\u{0301}")])
    func aFeedWrittenForEitherUnicodeFormIsRead(written: String, stored: String) async throws {
        let home = try TempHome()
        let path = home.url.path + "/" + written + "/home"
        let file = StatusLineFeed.feedFile(configDirPath: path, root: home.root)
        var object = usageJSONObject(String(data: try usageFixture("statusline-feed.json"), encoding: .utf8) ?? "")
        object["configDir"] = path
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: object).write(to: file)
        let reader = StatusLineUsageProvider(root: home.root, clock: FakeClock(usageEpoch))
        let target = UsageTarget(accountId: "acc-1", configDir: URL(fileURLWithPath: home.url.path + "/" + stored
            + "/home"), pollInterval: 300)
        let snapshot = try #require(await reader.read(target))
        #expect(snapshot.status == .fresh)
        #expect(snapshot.fiveHourPct == 23.5)
    }
}
