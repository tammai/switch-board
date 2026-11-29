import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct UsageWindowTests {
    @Test func usedPercentageAndUtilizationReadTheSameFigure() {
        #expect(UsageFields.percent(usageJSONObject(#"{"used_percentage": 72.5}"#)) == 72.5)
        #expect(UsageFields.percent(usageJSONObject(#"{"utilization": 72.5}"#)) == 72.5)
        #expect(UsageFields.percent(usageJSONObject(#"{"utilization": 41}"#)) == 41)
    }

    @Test func usedPercentageWinsOverUtilization() {
        #expect(UsageFields.percent(usageJSONObject(#"{"used_percentage": 10, "utilization": 90}"#)) == 10)
    }

    @Test func zeroAndHundredAreValidFigures() {
        #expect(UsageFields.percent(usageJSONObject(#"{"used_percentage": 0}"#)) == 0)
        #expect(UsageFields.percent(usageJSONObject(#"{"used_percentage": 100}"#)) == 100)
    }

    @Test(arguments: [
        #"{}"#,
        #"{"used_percentage": "72"}"#,
        #"{"used_percentage": true}"#,
        #"{"used_percentage": false}"#,
        #"{"used_percentage": -1}"#,
        #"{"used_percentage": 100.5}"#,
        #"{"used_percentage": null}"#,
        #"{"utilization": [50]}"#
    ])
    func invalidFigureIsUnknownNeverZero(_ text: String) {
        #expect(UsageFields.percent(usageJSONObject(text)) == nil)
    }

    @Test func nonFiniteFigureIsUnknown() {
        #expect(UsageFields.percent(["used_percentage": Double.nan]) == nil)
        #expect(UsageFields.percent(["used_percentage": Double.infinity]) == nil)
    }

    @Test func resetSecondsMillisAndISOReadTheSameDate() {
        let forms: [Any] = [1_764_414_000, 1_764_414_000_000, 1_764_414_000.0,
                            "2025-11-29T11:00:00Z", "2025-11-29T11:00:00.000Z", "2025-11-29T12:00:00+01:00"]
        for form in forms {
            #expect(UsageFields.date(form) == fiveHourReset, "form \(form)")
        }
    }

    @Test func resetFromParsedJSONNumbersReadsTheSame() {
        let object = usageJSONObject(#"{"s": 1764414000, "ms": 1764414000000}"#)
        #expect(UsageFields.date(object["s"]) == fiveHourReset)
        #expect(UsageFields.date(object["ms"]) == fiveHourReset)
    }

    @Test func unreadableResetIsNoDate() {
        let forms: [Any?] = [nil, "tomorrow", "1764414000", [1_764_414_000], true, NSNull()]
        for form in forms {
            #expect(UsageFields.date(form) == nil)
        }
    }

    @Test func windowCarriesFigureAndReset() {
        let window = UsageFields.window(usageJSONObject(#"{"utilization": 41, "resets_at": 1764414000}"#))
        #expect(window == UsageWindow(pct: 41, resetsAt: fiveHourReset))
    }
}
