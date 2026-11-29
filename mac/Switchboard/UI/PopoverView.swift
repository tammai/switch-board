import AppKit
import SwiftUI
import SwitchboardShared

/// The popover: title, the segmented tabs (⌘1–5) and the chosen tab, 360 pt wide (DESIGN.md §5, §10).
struct PopoverView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Switchboard").font(.headline)
            TabBar(selection: $model.tab)
                .frame(width: 332)
            // Anything wider than the 332 pt content column widens the whole stack, and the window clips it
            // on both edges.
            content
                .frame(width: 332, height: 440, alignment: .top)
        }
        .padding(14)
        .frame(width: 360)
        .background { shortcuts }
    }

    @ViewBuilder private var content: some View {
        switch model.launchState {
        case .starting:
            VStack(spacing: 12) {
                ProgressView("Loading accounts…")
                quit
            }
            .frame(maxWidth: .infinity, minHeight: 120)
        case .failed(let text):
            VStack(alignment: .leading, spacing: 12) {
                Text(text).font(.callout)
                quit
            }
        case .ready:
            switch model.tab {
            case .accounts: AccountsView(model: model)
            case .sessions:
                SessionsTabView(dashboard: model.sessionsDashboard) {
                    SessionsPanelController.shared.show(model: model)
                }
            case .usage: UsageView(summaries: model.usage)
            case .activity: ActivityView(rows: model.activity)
            case .settings: SettingsView(model: model)
            }
        }
    }

    private var quit: some View {
        Button("Quit Switchboard") { NSApplication.shared.terminate(nil) }
            .buttonStyle(.bordered)
            .keyboardShortcut("q")
    }

    /// ⌘1–5 pick a tab (DESIGN.md §12); the buttons themselves aren't shown.
    private var shortcuts: some View {
        ForEach(PopoverTab.allCases) { tab in
            Button(tab.title) { model.tab = tab }
                .keyboardShortcut(KeyEquivalent(Character(String(tab.rawValue + 1))), modifiers: .command)
                .hidden()
        }
    }
}

extension View {
    /// Scroll content keeps the popover's inset while the scroller sits on the window's edge.
    func popoverScrollEdge() -> some View {
        contentMargins(.horizontal, 14, for: .scrollContent)
            .padding(.horizontal, -14)
    }
}

/// The popover's segmented tabs, filling the content column with equal segments. SwiftUI's segmented `Picker`
/// sizes itself to its labels, so it can't line up with the content edges on every tab.
private struct TabBar: NSViewRepresentable {
    @Binding var selection: PopoverTab

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(
            labels: PopoverTab.allCases.map(\.title), trackingMode: .selectOne,
            target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        control.controlSize = .small
        control.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        control.segmentDistribution = .fillEqually
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        control.setAccessibilityLabel("Tab")
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.selection = $selection
        control.selectedSegment = selection.rawValue
    }

    func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }

    final class Coordinator: NSObject {
        var selection: Binding<PopoverTab>

        init(selection: Binding<PopoverTab>) { self.selection = selection }

        @MainActor @objc func changed(_ sender: NSSegmentedControl) {
            if let tab = PopoverTab(rawValue: sender.selectedSegment) { selection.wrappedValue = tab }
        }
    }
}
