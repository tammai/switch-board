import SwiftUI
import SwitchboardShared

/// The Activity tab: the last 20 switches with their result (SPEC §6).
struct ActivityView: View {
    let rows: [ActivityRow]

    var body: some View {
        if rows.isEmpty {
            Text("No switches yet")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 120)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(rows) { row in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(row.time).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            Text(row.text).font(.callout)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .popoverScrollEdge()
        }
    }
}
