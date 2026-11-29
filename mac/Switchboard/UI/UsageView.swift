import Charts
import SwiftUI
import SwitchboardShared

/// The Usage tab: each account's stored 7-day figures and its upcoming resets (SPEC §6).
struct UsageView: View {
    let summaries: [UsageSummary]

    var body: some View {
        if summaries.allSatisfy({ $0.points.isEmpty && $0.resets.isEmpty }) {
            Text("No usage data yet")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 120)
        } else {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(summaries) { summary in
                        VStack(alignment: .leading, spacing: 8) {
                            Label(summary.label, systemImage: "gauge.with.dots.needle.67percent")
                                .font(.callout.weight(.semibold))
                            if summary.points.isEmpty {
                                Text("No weekly figures stored yet").font(.caption).foregroundStyle(.secondary)
                            } else {
                                Chart(summary.points, id: \.date) { point in
                                    LineMark(x: .value("Time", point.date), y: .value("Weekly %", point.pct))
                                }
                                .chartYScale(domain: 0...100)
                                .chartXAxis(.hidden)
                                .frame(height: 44)
                                .accessibilityLabel("Weekly usage over 7 days for \(summary.label)")
                            }
                            ForEach(summary.resets, id: \.self) { reset in
                                Text(reset).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .card()
                    }
                }
            }
            .popoverScrollEdge()
        }
    }
}
