import Foundation
import Testing
@testable import SwitchboardShared

private func parse(_ data: Data) -> UsageSnapshot {
    EndpointUsageParser.snapshot(body: data, accountId: "acc-1", fetchedAt: usageEpoch)
}

@Suite struct EndpointUsageParserTests {
    @Test func fullResponseGivesEveryField() throws {
        let snapshot = parse(try usageFixture("endpoint.full.json"))
        #expect(snapshot.status == .fresh)
        #expect(snapshot.source == .endpoint)
        #expect(snapshot.accountId == "acc-1")
        #expect(snapshot.fetchedAt == usageEpoch)
        #expect(snapshot.fiveHourPct == 72.5)
        #expect(snapshot.fiveHourResetsAt == fiveHourReset)
        #expect(snapshot.sevenDayPct == 41)
        #expect(snapshot.sevenDayResetsAt == sevenDayReset)
        #expect(snapshot.raw != nil)
    }

    @Test func scopedWeeklyComesOnlyFromWeeklyScopedLimits() throws {
        let snapshot = parse(try usageFixture("endpoint.full.json"))
        #expect(snapshot.scopedWeekly == [ScopedWeeklyUsage(model: "Model A", pct: 12, resetsAt: sevenDayReset)])
    }

    @Test func extraUsageIsKeptAsJSONText() throws {
        let snapshot = parse(try usageFixture("endpoint.full.json"))
        let text = try #require(snapshot.extraUsage)
        let object = usageJSONObject(text)
        #expect(object["is_enabled"] as? Bool == true)
        #expect(object["monthly_limit"] as? Int == 5000)
        #expect(object["used_credits"] as? Int == 150)
    }

    @Test(arguments: ["endpoint.utilization-seconds.json", "endpoint.millis.json"])
    func otherFigureAndResetFormsReadTheSame(_ fixture: String) throws {
        let snapshot = parse(try usageFixture(fixture))
        #expect(snapshot.status == .fresh)
        #expect(snapshot.fiveHourPct == 72.5)
        #expect(snapshot.fiveHourResetsAt == fiveHourReset)
        #expect(snapshot.sevenDayPct == 41)
        #expect(snapshot.sevenDayResetsAt == sevenDayReset)
        #expect(snapshot.extraUsage == nil)
    }

    @Test func nullWindowIsUnknownWhileTheOtherReads() throws {
        let snapshot = parse(try usageFixture("endpoint.null-window.json"))
        #expect(snapshot.status == .fresh)
        #expect(snapshot.fiveHourPct == nil)
        #expect(snapshot.fiveHourResetsAt == nil)
        #expect(snapshot.sevenDayPct == 41)
        #expect(snapshot.sevenDayResetsAt == sevenDayReset)
        #expect(snapshot.scopedWeekly == nil)
    }

    @Test func weeklyScopedEntryWithoutModelNameIsSkipped() {
        let body = #"""
        {"five_hour": {"used_percentage": 5}, "limits": [
          {"kind": "weekly_scoped", "scope": "all", "used_percentage": 9},
          {"kind": "weekly_scoped", "scope": {"model": {"display_name": "Model B"}}, "utilization": 30}
        ]}
        """#
        let snapshot = parse(Data(body.utf8))
        #expect(snapshot.status == .fresh)
        #expect(snapshot.scopedWeekly == [ScopedWeeklyUsage(model: "Model B", pct: 30, resetsAt: nil)])
    }
}

@Suite struct EndpointUnknownShapeTests {
    private func expectUnknown(_ snapshot: UsageSnapshot) {
        #expect(snapshot.status == .unknown)
        #expect(snapshot.source == .endpoint)
        #expect(snapshot.fiveHourPct == nil)
        #expect(snapshot.sevenDayPct == nil)
        #expect(snapshot.fiveHourResetsAt == nil)
        #expect(snapshot.sevenDayResetsAt == nil)
        #expect(snapshot.scopedWeekly == nil)
        #expect(snapshot.extraUsage == nil)
    }

    @Test(arguments: ["endpoint.error-body.json", "endpoint.wrong-types.json"])
    func reshapedFixtureIsUnknown(_ fixture: String) throws {
        expectUnknown(parse(try usageFixture(fixture)))
    }

    @Test(arguments: [
        "not json at all",
        "",
        "[1, 2, 3]",
        "42",
        "{}",
        #"{"five_hour": {"used_percentage": "high"}}"#,
        #"{"five_hour": {"used_percentage": 20}, "limits": "none"}"#,
        #"{"five_hour": {"used_percentage": 20}, "seven_day": 41}"#,
        #"{"five_hour": {"used_percentage": 20}, "extra_usage": "on"}"#,
        #"{"limits": [{"kind": "monthly", "used_percentage": 3}]}"#,
        #"{"five_hour": {"used_percentage": 200}, "seven_day": {"used_percentage": -4}}"#
    ])
    func unknownShapeHasNoFigures(_ body: String) {
        expectUnknown(parse(Data(body.utf8)))
    }
}
