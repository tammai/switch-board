import Foundation

/// How *Stop* went.
public enum StopOutcome: Sendable, Equatable {
    case stopped
    /// The session may be mid-turn: ask the user, then call again with `confirmed`.
    case needsConfirmation
    case notTouched(NotTouchedReason)
    /// Survived SIGINT and SIGTERM; never killed.
    case couldNotStop
    case notFound
}

/// Per-session *Stop*, *Focus* and *Copy resume command* (contract SR4.2–SR4.4).
public struct SessionActions: Sendable {
    private let sessions: @Sendable () async -> [RunningSession]
    private let signaller: any ProcessSignaller
    private let terminals: any TerminalController
    private let clock: any WallClock

    /// Actions on the sessions `sessions` returns (the registry's `refresh`).
    public init(sessions: @escaping @Sendable () async -> [RunningSession], signaller: any ProcessSignaller,
                terminals: any TerminalController, clock: any WallClock) {
        self.sessions = sessions
        self.signaller = signaller
        self.terminals = terminals
        self.clock = clock
    }

    /// Exits the session gracefully; anything but an idle session needs `confirmed`.
    public func stop(id: String, confirmed: Bool) async -> StopOutcome {
        // Looked up afresh, so the pid signalled is the one the latest scan shows for this session.
        guard let row = await sessions().first(where: { $0.id == id }), row.state != .endedUnexpectedly,
              let pid = row.pid else { return .notFound }
        if let reason = RestartPlanner.untouchable(row) { return .notTouched(reason) }
        if row.state != .idle, !confirmed { return .needsConfirmation }
        return await GracefulExit.stop(pid, signaller: signaller, clock: clock) ? .stopped : .couldNotStop
    }

    /// Brings the session's tab, VS Code window or Orca forward.
    public func focus(_ session: RunningSession) async -> ControlResult {
        switch (session.place, session.tty, session.cwd) {
        case let (.terminal, tty?, _): await terminals.focus(.tab(TerminalTab(app: .terminal, tty: tty)))
        case let (.iterm, tty?, _): await terminals.focus(.tab(TerminalTab(app: .iterm, tty: tty)))
        case let (.vscode, _, folder?): await terminals.focus(.vscode(folder: folder))
        case (.orca, _, _): await terminals.focus(.orca)
        default: .refused
        }
    }

    /// The command that resumes this session on its own account; nil when that account or id is unknown.
    public static func resumeCommand(for session: RunningSession) -> String? {
        guard let sessionId = session.sessionId else { return nil }
        switch session.configDir {
        case .systemDefault: return ResumeCommand.make(sessionId: sessionId, cwd: session.cwd, configDir: nil)
        case let .path(path): return ResumeCommand.make(sessionId: sessionId, cwd: session.cwd, configDir: path)
        case .unknown: return nil
        }
    }
}
