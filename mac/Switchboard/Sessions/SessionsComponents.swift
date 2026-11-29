import AppKit
import SwiftUI
import SwitchboardShared

/// A session's state as symbol and text (DESIGN.md §4, §8): never colour alone.
struct SessionStateLabel: View {
    let item: SessionItem
    var showsText = true

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: item.stateSymbol)
                .foregroundStyle(colour)
                .accessibilityHidden(true)
            if showsText {
                // Only the symbol carries the colour: red text on the panel background falls under 4.5 : 1.
                Text(item.stateText)
            }
        }
    }

    private var colour: Color {
        switch item.state {
        case .working: .accentColor
        case .needsYou: Color(nsColor: .systemRed)
        case .endedUnexpectedly: Color(nsColor: .systemOrange)
        case .idle, .unknown: .secondary
        }
    }
}

/// The account's identity dot and label.
struct SessionAccountLabel: View {
    let item: SessionItem

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(item.tint?.colour ?? .clear)
                .overlay { if item.tint == nil { Circle().strokeBorder(Color(nsColor: .separatorColor)) } }
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(item.accountLabel)
        }
    }
}

/// "Needs you · N": filters the list to sessions that need you (DESIGN.md §5, custom glass #2).
struct NeedsYouChip: View {
    @Bindable var dashboard: SessionsDashboard

    var body: some View {
        Toggle(isOn: $dashboard.needsYouOnly) {
            Label(dashboard.needsYouChipText, systemImage: "exclamationmark.bubble.fill")
                .font(.callout.weight(dashboard.needsYouOnly ? .semibold : .regular))
                .monospacedDigit()
                // Inside the label, so the whole capsule (at least 28 pt high) takes the click.
                .padding(.horizontal, 12)
                .frame(minHeight: 28)
                .contentShape(Capsule())
        }
        .toggleStyle(.button)
        .buttonStyle(.plain)
        .glassSurface(in: Capsule(), tint: Color(nsColor: .systemRed))
        .disabled(dashboard.needsYouCount == 0 && !dashboard.needsYouOnly)
        .accessibilityLabel(dashboard.needsYouOnly ? "Showing only sessions that need you"
                            : "Show only the \(dashboard.needsYouCount) sessions that need you")
    }
}

/// The actions a row offers, for its menu and context menu (contract D3).
struct SessionActionButtons: View {
    let item: SessionItem
    let dashboard: SessionsDashboard

    var body: some View {
        if item.actions.contains(.focus) {
            Button("Focus", systemImage: "scope") { Task { await dashboard.focus(item.id) } }
        }
        if item.actions.contains(.switchInOrca) {
            Button("Switch in Orca", systemImage: "square.stack.3d.up") {
                Task { await dashboard.switchInOrca(item.id) }
            }
        }
        if item.actions.contains(.move) {
            Menu("Move to Account", systemImage: "arrow.right.circle") {
                ForEach(item.moveTargets) { target in
                    Button(target.label) { Task { await dashboard.move([item.id], to: target.id) } }
                }
            }
        }
        if item.actions.contains(.copyResumeCommand) {
            Button("Copy Resume Command") { dashboard.copyResumeCommand(item.id) }
        }
        if item.actions.contains(.openFolder) {
            Button("Open Folder") { dashboard.openFolder(item.id) }
        }
        if item.actions.contains(.revealTranscript) {
            Button("Reveal Transcript") { dashboard.revealTranscript(item.id) }
        }
        if item.actions.contains(.stop) {
            Divider()
            Button("Stop", systemImage: "stop.circle", role: .destructive) {
                Task { await dashboard.stop([item.id]) }
            }
        }
    }
}

/// The last action's result, until dismissed; VoiceOver reads each new one.
struct SessionsNotice: View {
    let dashboard: SessionsDashboard

    var body: some View {
        // A container that is always there, so the change is seen even when there was no notice before.
        VStack(spacing: 0) { content }.onChange(of: dashboard.notice) { _, notice in
            if let notice { AccessibilityNotification.Announcement(notice).post() }
        }
    }

    @ViewBuilder private var content: some View {
        if let notice = dashboard.notice {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(notice).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                Spacer(minLength: 0)
                Button("Dismiss") { dashboard.dismissNotice() }
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
    }
}

/// Asks before stopping sessions that may be mid-turn (contract D4.3); *Stop* is destructive.
private struct StopConfirmation: ViewModifier {
    let dashboard: SessionsDashboard

    func body(content: Content) -> some View {
        let question = dashboard.stopQuestion
        content.confirmationDialog(
            question?.title ?? "",
            isPresented: Binding(get: { dashboard.stopQuestion != nil },
                                 set: { if !$0 { dashboard.cancelStop() } }),
            titleVisibility: .visible, presenting: question
        ) { asked in
            // The question is captured: the dialog clears its binding before this action runs.
            Button("Stop", role: .destructive) { Task { await dashboard.confirm(asked) } }
            Button("Cancel", role: .cancel) { dashboard.cancelStop() }
        } message: { asked in
            Text(asked.message)
        }
    }
}

extension View {
    func stopConfirmation(_ dashboard: SessionsDashboard) -> some View {
        modifier(StopConfirmation(dashboard: dashboard))
    }
}
