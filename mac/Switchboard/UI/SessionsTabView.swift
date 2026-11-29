import SwiftUI
import SwitchboardShared

/// The popover's Sessions tab: the dashboard grouped, with search, group-by, the "needs you" chip and a pop-out
/// button (SPEC §4f, §6). Multi-select and the bulk bar live in the panel.
struct SessionsTabView: View {
    @Bindable var dashboard: SessionsDashboard
    let popOut: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                TextField("Search projects", text: $dashboard.searchText)
                    .textFieldStyle(.roundedBorder)
                Picker("Group by", selection: $dashboard.grouping) {
                    ForEach(SessionGrouping.allCases) { grouping in Text(grouping.title).tag(grouping) }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .help("Group by")
                Button(action: popOut) {
                    Image(systemName: "rectangle.portrait.on.rectangle.portrait")
                }
                .buttonStyle(.bordered)
                .help("Pop out sessions dashboard")
                .accessibilityLabel("Pop out sessions dashboard")
            }
            if dashboard.needsYouCount > 0 || dashboard.needsYouOnly {
                NeedsYouChip(dashboard: dashboard)
            }
            SessionsNotice(dashboard: dashboard)
            content
        }
        .stopConfirmation(dashboard)
    }

    @ViewBuilder private var content: some View {
        let groups = dashboard.groups
        if !dashboard.hasSessions {
            emptyText("No Claude Code sessions running")
        } else if groups.isEmpty {
            emptyText("No sessions match")
        } else {
            List {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.items) { item in SessionCompactRow(item: item, dashboard: dashboard) }
                    } header: {
                        Text(group.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func emptyText(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 120)
    }
}

/// One session in the popover: state, project, account and place, and a menu of its actions.
private struct SessionCompactRow: View {
    let item: SessionItem
    let dashboard: SessionsDashboard

    var body: some View {
        HStack(spacing: 8) {
            SessionStateLabel(item: item, showsText: false)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.project).font(.callout.weight(.semibold)).lineLimit(1)
                HStack(spacing: 4) {
                    SessionAccountLabel(item: item)
                    Text("· \(item.stateText) · \(item.placeText)")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                if item.isLimited {
                    Text(item.detailHint).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.accessibilityLabel)
            Spacer(minLength: 0)
            if item.isBusy { ProgressView().controlSize(.small).accessibilityLabel("Moving or stopping") }
            Menu {
                SessionActionButtons(item: item, dashboard: dashboard)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .frame(minWidth: 28, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(item.actions.isEmpty)
            .accessibilityLabel("Actions for \(item.project)")
        }
        .padding(.vertical, 8)
        .contextMenu { SessionActionButtons(item: item, dashboard: dashboard) }
    }
}
