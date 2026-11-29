import Foundation
import Testing
@testable import SwitchboardShared

private func event(_ account: String, _ window: UsageWindowKind, _ threshold: Int, _ pct: Double,
                   suggest: String?) -> UsageThresholdEvent {
    UsageThresholdEvent(accountId: account, window: window, threshold: threshold, pct: pct,
                        suggestedAccountId: suggest)
}

@Suite struct UsageThresholdTests {
    @Test func crossingEightyFiresOneEventNamingTheAccountWithMostHeadroom() {
        var tracker = UsageThresholdTracker(thresholds: [80, 95])
        #expect(tracker.update([reading("a", five: 70), reading("b", five: 10)]).isEmpty)
        let events = tracker.update([reading("a", five: 81), reading("b", five: 10)])
        #expect(events == [event("a", .fiveHour, 80, 81, suggest: "b")])
    }

    @Test func stayingAboveFiresNothing() {
        var tracker = UsageThresholdTracker(thresholds: [80, 95])
        _ = tracker.update([reading("a", five: 81)])
        #expect(tracker.update([reading("a", five: 85)]).isEmpty)
        #expect(tracker.update([reading("a", five: 81)]).isEmpty)
    }

    @Test func jumpingPastBothFiresOnlyTheHighest() {
        var tracker = UsageThresholdTracker(thresholds: [80, 95])
        _ = tracker.update([reading("a", five: 70)])
        #expect(tracker.update([reading("a", five: 96)]) == [event("a", .fiveHour, 95, 96, suggest: nil)])
    }

    @Test func risingFromEightyToNinetyFiveFiresAgain() {
        var tracker = UsageThresholdTracker(thresholds: [80, 95])
        _ = tracker.update([reading("a", five: 85)])
        #expect(tracker.update([reading("a", five: 95)]) == [event("a", .fiveHour, 95, 95, suggest: nil)])
    }

    @Test func droppingBelowReArms() {
        var tracker = UsageThresholdTracker(thresholds: [80, 95])
        #expect(tracker.update([reading("a", five: 81)]).count == 1)
        #expect(tracker.update([reading("a", five: 50)]).isEmpty)
        #expect(tracker.update([reading("a", five: 82)]) == [event("a", .fiveHour, 80, 82, suggest: nil)])
    }

    @Test func firstReadingCountsFromZero() {
        var tracker = UsageThresholdTracker(thresholds: [80, 95])
        #expect(tracker.update([reading("a", five: 85)]) == [event("a", .fiveHour, 80, 85, suggest: nil)])
    }

    @Test func sevenDayWindowFiresToo() {
        var tracker = UsageThresholdTracker(thresholds: [80, 95])
        #expect(tracker.update([reading("a", five: 10, seven: 90)]) == [event("a", .sevenDay, 80, 90, suggest: nil)])
    }

    @Test(arguments: [UsageStatus.stale, .unknown, .authError, .rateLimited])
    func notFreshReadingsNeverFire(_ status: UsageStatus) {
        var tracker = UsageThresholdTracker(thresholds: [80, 95])
        #expect(tracker.update([reading("a", five: 90, status: status)]).isEmpty)
        #expect(tracker.update([reading("a", five: 90)]) == [event("a", .fiveHour, 80, 90, suggest: nil)])
    }

    @Test func suggestionIsTheOtherAccountWithTheLowestHigherWindow() {
        var tracker = UsageThresholdTracker(thresholds: [80, 95])
        let events = tracker.update([
            reading("a", five: 85),
            reading("b", five: 40, seven: 60),
            reading("c", five: 50, seven: 50),
            reading("d", five: 1, status: .stale)
        ])
        #expect(events == [event("a", .fiveHour, 80, 85, suggest: "c")])
    }

    @Test func suggestionTiesGoToTheLowerAccountId() {
        var tracker = UsageThresholdTracker(thresholds: [80, 95])
        let events = tracker.update([reading("a", five: 85), reading("c", five: 50), reading("b", seven: 50)])
        #expect(events.first?.suggestedAccountId == "b")
    }

    @Test func noSuggestionWhenNoOtherAccountIsLower() {
        var tracker = UsageThresholdTracker(thresholds: [80, 95])
        let events = tracker.update([reading("a", five: 85), reading("b", five: 90), reading("c")])
        #expect(events.filter { $0.accountId == "a" } == [event("a", .fiveHour, 80, 85, suggest: nil)])
    }
}
