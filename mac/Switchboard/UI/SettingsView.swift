import AppKit
import KeyboardShortcuts
import SwiftUI
import SwitchboardShared

/// The Settings tab (SPEC §6): Orca, *On switch*, integrations (opt-in, off until turned on), usage, general.
struct SettingsView: View {
    let model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                section("Orca") {
                    toggle("Use Orca when available", \.useOrca)
                    Text(model.orcaStatus).font(.caption).foregroundStyle(.secondary)
                }
                section("On switch") {
                    HStack {
                        Text("Running sessions")
                        Spacer()
                        Picker("Running sessions", selection: binding(\.onSwitch)) {
                            Text("Restart automatically").tag(OnSwitch.restart)
                            Text("New sessions only").tag(OnSwitch.keep)
                            Text("Ask each time").tag(OnSwitch.ask)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    Divider()
                    HStack {
                        Text(maxWait).monospacedDigit()
                        Spacer()
                        Stepper(maxWait, value: binding(\.restartMaxWaitSec), in: 30...600, step: 30)
                            .labelsHidden()
                    }
                }
                section("Integrations") {
                    ForEach(model.integrations) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle(item.title, isOn: Binding(
                                get: { item.isOn },
                                set: { isOn in Task { await model.setIntegration(item.name, on: isOn) } }))
                            if let message = item.message {
                                Text(message).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Divider()
                    }
                    toggle("Share conversation history across accounts", \.shareHistory)
                }
                section("Usage") {
                    toggle("Poll the usage endpoint (reads Claude Code's sign-in from the Keychain)", \.usageEndpoint)
                    Text("Notify at " + model.settings.notifyThresholds.map { "\($0) %" }.joined(separator: " and "))
                        .font(.caption).foregroundStyle(.secondary)
                    Divider()
                    toggle("Notify when Orca switches the account", \.notifyOnOrcaSwitch)
                }
                section("Shortcuts") {
                    ForEach(GlobalShortcut.all) { shortcut in
                        HStack {
                            Text(shortcut.title)
                            Spacer()
                            KeyboardShortcuts.Recorder(for: GlobalShortcuts.name(shortcut))
                                .accessibilityLabel(shortcut.title)
                        }
                        if shortcut != GlobalShortcut.all.last { Divider() }
                    }
                }
                section("Doctor") {
                    DoctorView(model: model)
                }
                section("General") {
                    Toggle("Launch at login", isOn: Binding(
                        get: { model.settings.launchAtLogin },
                        set: { isOn in Task { await model.setLaunchAtLogin(isOn) } }))
                    if let message = model.message {
                        Text(message).font(.caption).foregroundStyle(.secondary)
                    }
                    Divider()
                    Button("Quit Switchboard") { NSApplication.shared.terminate(nil) }
                        .buttonStyle(.bordered)
                        .keyboardShortcut("q")
                }
            }
        }
        .popoverScrollEdge()
        .toggleStyle(TrailingSwitch())
    }

    private var maxWait: String {
        let seconds = model.settings.restartMaxWaitSec
        return "Max wait: \(seconds / 60) min" + (seconds % 60 == 0 ? "" : " \(seconds % 60) s")
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }

    private func binding<Value: Sendable>(_ key: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(get: { model.settings[keyPath: key] },
                set: { value in Task { await model.updateSettings { $0[keyPath: key] = value } } })
    }

    private func toggle(_ title: String, _ key: WritableKeyPath<AppSettings, Bool>) -> some View {
        Toggle(title, isOn: binding(key))
    }
}

/// Label on the leading edge, a small switch on the trailing edge, as a grouped form lays out its rows.
private struct TrailingSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline) {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("", isOn: configuration.$isOn)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
        }
    }
}
