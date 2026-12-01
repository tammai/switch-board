import AppKit
import SwiftUI
import SwitchboardShared

/// Settings › Doctor: *Run doctor*, when it last ran, and one row per check with its fix (contract DR1, DR3).
struct DoctorView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Button("Run doctor") { Task { await model.runDoctor() } }
                    .buttonStyle(.bordered)
                    .disabled(model.isDoctorRunning || model.launchState != .ready)
                if model.isDoctorRunning {
                    ProgressView().controlSize(.small).accessibilityLabel("Running doctor")
                }
                Spacer()
                if let ranAt = model.doctorRanAt {
                    Text(ranAt).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if model.doctorChecks.isEmpty && !model.isDoctorRunning {
                Text("Checks Orca, Claude Code, Claude Desktop, the active account file, profiles and integrations. "
                     + "Changes nothing unless you choose Fix.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(model.doctorChecks) { check in
                Divider()
                row(check)
            }
        }
    }

    private func row(_ check: DoctorCheck) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: Self.symbol(check.state))
                .foregroundStyle(Self.color(check.state))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(check.title)
                Text(check.detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(check.title), \(Self.spoken(check.state)), \(check.detail)")
            Spacer(minLength: 0)
            if let fix = check.fix {
                Button("Fix") { Task { await model.applyDoctorFix(fix) } }
                    .buttonStyle(.bordered)
                    .disabled(model.isDoctorRunning || (fix == .finishDesktopRecovery && model.isDesktopBusy))
                    .accessibilityLabel("Fix \(check.title)")
            }
        }
    }

    private static func symbol(_ state: DoctorState) -> String {
        switch state {
        case .passed: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .problem: "xmark.octagon.fill"
        }
    }

    private static func color(_ state: DoctorState) -> Color {
        switch state {
        case .passed: Color(nsColor: .systemGreen)
        case .warning: Color(nsColor: .systemOrange)
        case .problem: Color(nsColor: .systemRed)
        }
    }

    private static func spoken(_ state: DoctorState) -> String {
        switch state {
        case .passed: "OK"
        case .warning: "warning"
        case .problem: "problem"
        }
    }
}
