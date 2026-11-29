import SwiftUI
import SwitchboardShared

/// The Accounts tab: one card per account, *Switch Code*, and the footer (SPEC §6).
struct AccountsView: View {
    let model: AppModel
    @State private var newLabel = ""
    @State private var addingAccount = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(model.accounts) { row in
                        AccountRowView(row: row, switching: model.switchingAccountId) {
                            Task { await model.switchCode(to: row.id) }
                        }
                    }
                }
            }
            .popoverScrollEdge()
            if let message = model.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
            addAccount
            HStack {
                Button("Add account…") { addingAccount.toggle() }
                    .buttonStyle(.bordered)
                    .disabled(model.isWaitingForSignIn)
                Spacer()
                if let age = model.dataAge {
                    Text(age).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                if model.isRefreshing {
                    ProgressView().controlSize(.small).accessibilityLabel("Refreshing")
                }
                Button {
                    Task { await model.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(model.isRefreshing)
                .accessibilityLabel("Refresh usage and accounts")
                .help("Refresh")
            }
        }
    }

    @ViewBuilder private var addAccount: some View {
        if model.isWaitingForSignIn {
            VStack(alignment: .leading, spacing: 8) {
                Text(model.addAccountStatus ?? "").font(.caption)
                HStack {
                    Button("Check") { Task { await model.checkAddAccount() } }.buttonStyle(.borderedProminent)
                    Button("Cancel") { Task { await model.cancelAddAccount() } }.buttonStyle(.bordered)
                }
            }
            .card()
        } else if addingAccount {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Name (optional)", text: $newLabel)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Button("Open Terminal to sign in") {
                        let label = newLabel
                        addingAccount = false
                        newLabel = ""
                        Task { await model.startAddAccount(label: label) }
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Cancel") { addingAccount = false }.buttonStyle(.bordered)
                }
            }
            .card()
        } else if let status = model.addAccountStatus {
            Text(status).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// One account card: identity, usage bars, status and *Switch Code*.
struct AccountRowView: View {
    let row: AccountRow
    /// The account a switch is running for, if any: every *Switch Code* waits for it.
    let switching: String?
    let switchCode: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(row.tint.colour).frame(width: 8, height: 8).accessibilityHidden(true)
                Image(systemName: ownerSymbol).foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.label).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(meta).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                if row.isActive {
                    Text("Active").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                } else if switching == row.id {
                    ProgressView().controlSize(.small)
                } else {
                    Button(action: switchCode) {
                        Label("Switch Code to \(row.label)", systemImage: "arrow.triangle.2.circlepath")
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderedProminent)
                    .help("Switch Code to \(row.label)")
                    .disabled(!row.canSwitch || switching != nil)
                }
            }
            UsageBarView(title: "5-hour", bar: row.fiveHour)
            UsageBarView(title: "Weekly", bar: row.weekly)
            if let status = row.statusText {
                // The only explanation for a disabled *Switch Code*, so it reads as primary text, not meta.
                Text(status).font(.caption.weight(.semibold))
            }
        }
        .card()
        .modifier(SourceHelp(text: row.sourceText))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.accessibilityLabel)
        .accessibilityActions {
            if !row.isActive, row.canSwitch, switching == nil {
                Button("Switch Code to \(row.label)", action: switchCode)
            }
        }
    }

    private var ownerSymbol: String {
        if row.isSystem { return "person.crop.circle.badge.checkmark" }
        if row.isOrca { return "square.stack.3d.up" }
        return "person.crop.circle"
    }

    private var meta: String {
        ([row.ownerText] + [row.planText].compactMap { $0 }).joined(separator: " · ")
    }
}

/// The usage source as a tooltip, and no empty tooltip when the source isn't known.
private struct SourceHelp: ViewModifier {
    let text: String?

    func body(content: Content) -> some View {
        if let text { content.help(text) } else { content }
    }
}
