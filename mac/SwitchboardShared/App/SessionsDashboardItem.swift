import Foundation

/// How the dashboard groups its rows (contract D2.1).
public enum SessionGrouping: String, CaseIterable, Sendable, Identifiable {
    case account, project, state

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .account: "Account"
        case .project: "Project"
        case .state: "State"
        }
    }
}

/// An action a row may offer (contract D3).
public enum SessionRowAction: Sendable, Hashable {
    case focus, switchInOrca, move, stop, copyResumeCommand, openFolder, revealTranscript
}

/// An account as the dashboard knows it: its label, colour, and the config dir a move sends a session to (nil when
/// nothing can be moved there: no profile, or its folder is missing).
struct DashboardAccount: Sendable, Equatable {
    var id: String
    var label: String
    var tint: AccountTint
    var target: SessionTarget?

    static func make(_ account: Account, profile: CodeProfile?) -> DashboardAccount {
        let target: SessionTarget? = if account.id == Account.systemId {
            .systemDefault
        } else if let profile, profile.status != .missing {
            SessionTarget(configDir: profile.configDir)
        } else {
            nil
        }
        return DashboardAccount(id: account.id, label: account.label,
                                tint: account.owner == .system ? .gray : AccountTint(hex: account.color),
                                target: target)
    }
}

/// An account a row can be moved to.
public struct SessionMoveTarget: Sendable, Equatable, Identifiable {
    public let id: String
    public let label: String
    public let tint: AccountTint
}

/// One row of the Sessions tab and panel (contract D1).
public struct SessionItem: Sendable, Equatable, Identifiable {
    public let id: String
    /// The folder's name, or `Unknown folder`.
    public let project: String
    public let accountLabel: String
    /// The account's identity colour; nil when the account is unknown.
    public let tint: AccountTint?
    public let state: SessionState
    public let stateText: String
    /// The SF Symbol for the state (DESIGN.md §8).
    public let stateSymbol: String
    /// `Terminal · ttys003`.
    public let placeText: String
    public let started: String?
    public let lastActivity: String?
    /// Always nil until Switchboard reads titles (contract D1.3).
    public let title: String?
    /// Why title, model, context and cost are empty.
    public let detailHint: String
    /// Seen only by the process scan.
    public let isLimited: Bool
    public let accessibilityLabel: String
    public let actions: Set<SessionRowAction>
    public let moveTargets: [SessionMoveTarget]
    /// A move or stop is running on it.
    public let isBusy: Bool
    let accountId: String?
    let cwd: String?
}

/// Rows under one heading.
public struct SessionGroup: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let items: [SessionItem]
}

/// The question asked before stopping sessions that may be mid-turn (contract D4.3).
public struct StopQuestion: Sendable, Equatable {
    public let title: String
    public let message: String
    let ids: [String]
    let lines: [String]
    /// Sessions the same stop already stopped before asking again.
    let stoppedBefore: Int
}

enum SessionText {
    static let unknownAccount = "Unknown account"
    static let unknownFolder = "Unknown folder"
    static let limitedHint = "Started before session hooks were on: restart it for full details."
    static let unavailableHint = "Not available yet."

    static let sessionGone = "That session is no longer running."
    static let accountGone = "That account can't take sessions any more."

    /// The folder's name; a control, format or separator character from the hook file becomes a space (D1.1).
    static func project(_ cwd: String?) -> String {
        guard let cwd, !cwd.isEmpty else { return unknownFolder }
        let name = URL(fileURLWithPath: cwd).lastPathComponent
        guard !name.isEmpty else { return unknownFolder }
        let unsafe = CharacterSet.controlCharacters.union(.newlines).union(.illegalCharacters)
        return String(String.UnicodeScalarView(name.unicodeScalars.map { scalar in
            unsafe.contains(scalar) || scalar.properties.generalCategory == .format ? " " : scalar
        }))
    }

    static func state(_ state: SessionState) -> (text: String, symbol: String) {
        switch state {
        case .working: ("Working", "circle.fill")
        case .idle: ("Idle", "moon.zzz")
        case .needsYou: ("Needs you", "exclamationmark.bubble.fill")
        case .endedUnexpectedly: ("Ended unexpectedly", "exclamationmark.triangle")
        case .unknown: ("No hooks", "questionmark.circle")
        }
    }

    static func place(_ session: RunningSession) -> String {
        let name = switch session.place {
        case .terminal: "Terminal"
        case .iterm: "iTerm2"
        case .vscode: "VS Code"
        case .orca: "Orca"
        case .other: "Other"
        case .unknown: "Unknown"
        }
        return session.tty.map { "\(name) · \($0)" } ?? name
    }

    // Why a session was left as it was (contract D5); nil for a session that was moved. One text per outcome:
    // splitting the table would only hide it.
    // swiftlint:disable:next cyclomatic_complexity
    static func why(_ outcome: RestartOutcome, account: String, target: String) -> String? {
        switch outcome {
        case .restarted: nil
        case .stillBusy: "still busy after the wait, left on \(account)"
        case .ended: "ended"
        case .alreadyOnTarget: "already on \(target)"
        case .notTouched(let reason): why(reason)
        case .couldNotStop: didntStop
        case .unsafeCommand: "its folder or account path can't be typed safely"
        case .cantRelaunch: "its tab couldn't be scripted, so it wasn't stopped"
        case .relaunchFailed: "stopped but didn't resume: resume it by hand"
        case .tooManySwitches: "switched too often, left as it is"
        case .kept: "kept"
        case .notFound: noLongerRunning
        }
    }

    static func why(_ reason: NotTouchedReason) -> String {
        switch reason {
        case .orca: "runs in Orca: switch it there"
        case .agentTeam: "part of an Agent Team"
        case .remote: "in a remote terminal"
        case .vscode: "runs in VS Code: reload VS Code instead"
        case .unknownPlace: "where it runs is unknown"
        case .noHooks: "started before session hooks were on"
        }
    }

    /// Why a stop left a session running.
    static func why(_ outcome: StopOutcome) -> String {
        switch outcome {
        case .notTouched(let reason): why(reason)
        case .couldNotStop: didntStop
        case .stopped, .needsConfirmation, .notFound: noLongerRunning
        }
    }

    static let alreadyBusy = "a move or stop is already running"
    static let didntStop = "didn't stop (never force-killed)"
    static let noLongerRunning = "no longer running"
}
