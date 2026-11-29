import Foundation

/// A session's state (contract SR1.7).
public enum SessionState: String, Sendable, Equatable {
    case working, idle
    case needsYou = "needs_you"
    case endedUnexpectedly = "ended_unexpectedly"
    /// A scan-only row: without hooks there is no state.
    case unknown
}

/// Where a session runs (contract SR2.4).
public enum SessionPlace: String, Sendable, Equatable {
    case terminal, iterm, vscode, orca, other
    /// The scan couldn't see the process, so Switchboard leaves it alone.
    case unknown
}

/// The config dir a session runs with.
public enum SessionConfigDir: Sendable, Equatable {
    case systemDefault
    case path(String)
    /// A scan-only row: the environment is never read.
    case unknown
}

/// One running Claude Code session, in memory only (docs/schema.md RunningSession).
public struct RunningSession: Sendable, Equatable, Identifiable {
    /// The session id, or `pid-<pid>` for a scan-only row.
    public var id: String
    /// Claude's session id; nil for a scan-only row.
    public var sessionId: String?
    /// Claude Code's process id.
    public var pid: Int32?
    /// The session's terminal, e.g. `ttys003`.
    public var tty: String?
    /// The account whose config dir it runs with; nil when unknown.
    public var accountId: String?
    /// The config dir it runs with.
    public var configDir: SessionConfigDir
    /// Working folder.
    public var cwd: String?
    /// Transcript file, from the hook.
    public var transcriptPath: String?
    /// Current state.
    public var state: SessionState
    /// Where it runs.
    public var place: SessionPlace
    /// Started by another Claude session (Agent Teams).
    public var agentTeam: Bool
    /// In a remote (SSH) terminal.
    public var remote: Bool
    /// Seen only by the process scan (no hooks).
    public var fromProcessScanOnly: Bool
    /// `SessionStart` time.
    public var startedAt: Date?
    /// Last hook event.
    public var lastActivityAt: Date?

    /// Whether Orca runs it (Orca moves those itself).
    public var inOrca: Bool { place == .orca }
}
