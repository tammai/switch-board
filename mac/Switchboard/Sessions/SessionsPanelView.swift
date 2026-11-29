import AppKit
import SwiftUI
import SwitchboardShared

/// The panel's content: the sessions `Table`, toolbar, search and the floating bulk-action bar (SPEC §4f, DESIGN §5).
struct SessionsPanelView: View {
    @Bindable var model: AppModel
    let setOnTop: (Bool) -> Void
    @State private var askingMove = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var dashboard = model.sessionsDashboard
        SessionsTable(dashboard: dashboard)
            // An inset, not an overlay, so the last rows can scroll out from under the bar.
            .safeAreaInset(edge: .bottom) {
                if !dashboard.selectedItems.isEmpty {
                    BulkActionBar(dashboard: dashboard)
                        .padding(.bottom, 14)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.15) : .smooth, value: dashboard.selectedItems.isEmpty)
            .safeAreaInset(edge: .top) {
                SessionsNotice(dashboard: dashboard).padding(.horizontal, 14).padding(.top, 8)
            }
        .background(Color(nsColor: .windowBackgroundColor))
        .searchable(text: $dashboard.searchText, placement: .toolbar, prompt: "Search projects")
        .toolbar { toolbar(dashboard) }
        .stopConfirmation(dashboard)
        .confirmationDialog("Move to Account", isPresented: $askingMove) {
            ForEach(dashboard.selectionMoveTargets) { target in
                Button(target.label) { Task { await dashboard.moveSelected(to: target.id) } }
            }
            Button("Cancel", role: .cancel) {}
        }
        .onDeleteCommand { Task { await dashboard.stopSelected() } }
        .background {
            // ⌘M (SPEC §6): the move question for the selection.
            Button("Move to Account") { askingMove = true }
                .keyboardShortcut("m", modifiers: .command)
                .disabled(dashboard.selectionMoveTargets.isEmpty)
                .hidden()
        }
        .onChange(of: model.settings.sessionsPanelOnTop) { _, onTop in setOnTop(onTop) }
    }

    private func setStayOnTop(_ onTop: Bool) {
        Task { await model.updateSettings { $0.sessionsPanelOnTop = onTop } }
    }

    @ToolbarContentBuilder private func toolbar(_ dashboard: SessionsDashboard) -> some ToolbarContent {
        @Bindable var dashboard = dashboard
        ToolbarItem {
            Picker("Group by", selection: $dashboard.grouping) {
                ForEach(SessionGrouping.allCases) { grouping in Text(grouping.title).tag(grouping) }
            }
            .pickerStyle(.segmented)
            .help("Group by")
        }
        ToolbarItem {
            NeedsYouChip(dashboard: dashboard)
        }
        ToolbarItem {
            Menu {
                ForEach(dashboard.moveAllSources) { source in
                    Menu("Everything on \(source.label)") {
                        ForEach(dashboard.moveAllTargets(from: source.id)) { target in
                            Button("To \(target.label)") {
                                Task { await dashboard.moveAll(from: source.id, to: target.id) }
                            }
                        }
                    }
                }
            } label: {
                Label("Move Everything On…", systemImage: "arrow.right.circle")
            }
            .disabled(dashboard.moveAllSources.isEmpty)
            .help("Move every session on one account to another")
        }
        ToolbarItem {
            Toggle(isOn: Binding(get: { model.settings.sessionsPanelOnTop }, set: setStayOnTop)) {
                Label("Stay on Top", systemImage: "pin")
            }
            .toggleStyle(.button)
            .help("Keep the Sessions panel above other windows")
        }
    }
}

/// Every running session in columns, grouped, multi-select; ↩ focuses, the context menu holds the row's actions.
private struct SessionsTable: View {
    @Bindable var dashboard: SessionsDashboard
    @State private var columns = TableColumnCustomization<SessionItem>()

    var body: some View {
        Table(of: SessionItem.self, selection: $dashboard.selection, columnCustomization: $columns) {
            TableColumn("State") { item in SessionStateLabel(item: item) }
                .width(min: 90, ideal: 130)
            TableColumn("Project") { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.project).fontWeight(.semibold)
                    if item.isLimited {
                        Text(item.detailHint).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
            .width(min: 100, ideal: 180)
            TableColumn("Account") { item in SessionAccountLabel(item: item) }
                .width(min: 90, ideal: 130)
            TableColumn("Where") { item in Text(item.placeText) }
                .width(min: 90, ideal: 130)
            TableColumn("Title") { item in EmptyDetail(text: item.title, hint: item.detailHint) }
                .customizationID(Self.titleColumn)
                .disabledCustomizationBehavior(.visibility)
            TableColumn("Model") { item in EmptyDetail(text: nil, hint: item.detailHint) }
            TableColumn("Context") { item in EmptyDetail(text: nil, hint: item.detailHint) }
            TableColumn("Cost") { item in EmptyDetail(text: nil, hint: item.detailHint) }
            TableColumn("Started") { item in Text(item.started ?? "").monospacedDigit() }
                .width(min: 50, ideal: 60)
            TableColumn("Last activity") { item in Text(item.lastActivity ?? "").monospacedDigit() }
                .width(min: 60, ideal: 80)
        } rows: {
            ForEach(dashboard.groups) { group in
                Section(group.title) {
                    ForEach(group.items) { item in TableRow(item) }
                }
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if ids.count == 1, let id = ids.first, let item = dashboard.items.first(where: { $0.id == id }) {
                SessionActionButtons(item: item, dashboard: dashboard)
            } else if ids.count > 1 {
                SeveralRowsMenu(ids: ids, dashboard: dashboard)
            }
        } primaryAction: { ids in
            dashboard.selection = ids
            Task { await dashboard.openSelected() }
        }
        // *Show session titles* off: the Title column isn't shown (contract D1.3).
        .onChange(of: dashboard.showsTitles, initial: true) { _, shows in
            columns[visibility: Self.titleColumn] = shows ? .visible : .hidden
        }
        .overlay {
            if !dashboard.hasSessions {
                ContentUnavailableView("No Claude Code sessions running", systemImage: "terminal")
            } else if dashboard.groups.isEmpty {
                ContentUnavailableView("No sessions match", systemImage: "magnifyingglass")
            }
        }
    }
}

extension SessionsTable {
    fileprivate static let titleColumn = "title"
}

/// *Move to* and *Stop* for several rows from the context menu (contract D4.5).
private struct SeveralRowsMenu: View {
    let ids: Set<String>
    let dashboard: SessionsDashboard

    var body: some View {
        let targets = dashboard.moveTargets(for: ids)
        Menu("Move \(ids.count) to Account", systemImage: "arrow.right.circle") {
            ForEach(targets) { target in
                Button(target.label) { Task { await dashboard.move(Array(ids), to: target.id) } }
            }
        }
        .disabled(targets.isEmpty)
        Divider()
        Button("Stop \(ids.count)", systemImage: "stop.circle", role: .destructive) {
            Task { await dashboard.stop(Array(ids)) }
        }
    }
}

/// Title, model, context and cost: empty until Switchboard reads them, with the reason as a tooltip (contract D1.3).
private struct EmptyDetail: View {
    let text: String?
    let hint: String

    var body: some View {
        Text(text ?? "")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .help(hint)
            // An empty cell would read its hint once per column; the Project cell already says a row is limited.
            .accessibilityHidden(text == nil)
    }
}

/// Floats at the bottom centre while rows are selected: *Move to…* and *Stop* for the selection (custom glass #1).
private struct BulkActionBar: View {
    let dashboard: SessionsDashboard

    var body: some View {
        let selected = dashboard.selectedItems
        let targets = dashboard.selectionMoveTargets
        HStack(spacing: 14) {
            Text(selected.count == 1 ? "1 selected" : "\(selected.count) selected")
                .font(.callout)
                .monospacedDigit()
            Menu {
                ForEach(targets) { target in
                    Button(target.label) { Task { await dashboard.moveSelected(to: target.id) } }
                }
            } label: {
                Label("Move to…", systemImage: "arrow.right.circle")
            }
            .fixedSize()
            .disabled(targets.isEmpty)
            Button("Stop", systemImage: "stop.circle", role: .destructive) {
                Task { await dashboard.stopSelected() }
            }
            .disabled(!selected.contains { $0.actions.contains(.stop) })
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 28)
        .glassSurface(in: Capsule())
    }
}
