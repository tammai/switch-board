import Foundation

/// The account a restart or move sends a session to, by config dir; nil = System default.
public struct SessionTarget: Sendable, Hashable {
    /// The target config dir; nil = System default.
    public let configDir: String?

    /// A target config dir; nil = System default.
    public init(configDir: String?) {
        self.configDir = configDir
    }

    /// System default (`~/.claude`).
    public static let systemDefault = SessionTarget(configDir: nil)
}

/// Why Switchboard leaves a session alone.
public enum NotTouchedReason: String, Sendable, Equatable {
    /// Orca moves its own sessions: offer "Switch in Orca".
    case orca
    case agentTeam
    case remote
    /// Can't be restarted from outside: ask to reload VS Code.
    case vscode
    case unknownPlace
    /// Seen only by the scan, so there is no session id to resume.
    case noHooks
}

/// What happened to one session on a switch, an answer or a move.
public enum RestartOutcome: Sendable, Equatable {
    case restarted
    /// *New sessions only* or a *Keep* answer: still on its account.
    case kept
    /// Not idle within *Max wait*: still running on its account.
    case stillBusy
    case ended
    case alreadyOnTarget
    case notTouched(NotTouchedReason)
    /// Survived SIGINT and SIGTERM; never killed, not relaunched.
    case couldNotStop
    /// The folder, config dir or session id can't be typed safely, so nothing was signalled.
    case unsafeCommand
    /// The tab couldn't be found or scripted before the stop, so nothing was signalled.
    case cantRelaunch
    /// Stopped, but the relaunch failed or the resumed session never showed up; the resume command still works.
    case relaunchFailed
    /// Switched again during each of 3 restarts: left on the last one.
    case tooManySwitches
    case notFound
}

// How a session stands against a target (contract SR3.1).
enum RestartPlan: Equatable {
    case notRunning, alreadyOnTarget, restartable
    case notTouched(NotTouchedReason)
}

enum RestartPlanner {
    static func plan(_ session: RunningSession, target: SessionTarget) -> RestartPlan {
        if session.state == .endedUnexpectedly { return .notRunning }
        if let reason = untouchable(session) { return .notTouched(reason) }
        if isOn(session, target) { return .alreadyOnTarget }
        if session.place == .vscode { return .notTouched(.vscode) }
        if session.sessionId == nil { return .notTouched(.noHooks) }
        return .restartable
    }

    // Sessions Switchboard never signals (constitution VI); an unknown place fails safe.
    static func untouchable(_ session: RunningSession) -> NotTouchedReason? {
        if session.place == .orca { return .orca }
        if session.agentTeam { return .agentTeam }
        if session.remote { return .remote }
        if session.place == .unknown { return .unknownPlace }
        return nil
    }

    static func isOn(_ session: RunningSession, _ target: SessionTarget) -> Bool {
        switch session.configDir {
        case .systemDefault: target.configDir == nil
        case let .path(path): target.configDir.map { configDirKey($0) == configDirKey(path) } ?? false
        case .unknown: false
        }
    }
}
