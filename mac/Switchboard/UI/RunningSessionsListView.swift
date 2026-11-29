import SwiftUI
import SwitchboardShared

/// The Sessions tab until F9's dashboard replaces this file: a plain list of the running sessions.
struct RunningSessionsListView: View {
    let sessions: [SessionRow]

    var body: some View {
        if sessions.isEmpty {
            Text("No Claude Code sessions running")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 120)
        } else {
            List(sessions) { row in
                HStack(spacing: 8) {
                    stateSymbol(row.state)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.folder).font(.callout.weight(.semibold)).lineLimit(1)
                        Text("\(row.accountLabel) · \(row.placeText)")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Text(row.stateText).font(.caption).foregroundStyle(stateColour(row.state))
                }
                .accessibilityElement(children: .combine)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .frame(minHeight: 200)
        }
    }

    @ViewBuilder private func stateSymbol(_ state: SessionState) -> some View {
        switch state {
        case .working: Image(systemName: "circle.fill").foregroundStyle(Color.accentColor).accessibilityHidden(true)
        case .idle: Image(systemName: "moon.zzz").foregroundStyle(.secondary).accessibilityHidden(true)
        case .needsYou:
            Image(systemName: "exclamationmark.bubble.fill").foregroundStyle(Color(nsColor: .systemRed))
                .accessibilityHidden(true)
        case .endedUnexpectedly, .unknown: EmptyView()
        }
    }

    private func stateColour(_ state: SessionState) -> Color {
        switch state {
        case .working: .accentColor
        case .needsYou: Color(nsColor: .systemRed)
        case .endedUnexpectedly: Color(nsColor: .systemOrange)
        case .idle, .unknown: .secondary
        }
    }
}
