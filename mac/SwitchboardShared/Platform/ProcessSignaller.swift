import Darwin

/// The only signals Switchboard sends a session: there is deliberately no case for SIGKILL (constitution VI).
public enum GracefulSignal: CaseIterable, Sendable {
    case interrupt, terminate

    /// The POSIX signal number.
    public var signalNumber: Int32 {
        switch self {
        case .interrupt: SIGINT
        case .terminate: SIGTERM
        }
    }
}

/// Signals processes and checks whether they are alive; tests use a fake, never a real process.
public protocol ProcessSignaller: Sendable {
    /// Sends `signal` to `pid`; false when no such process could be signalled.
    func send(_ signal: GracefulSignal, to pid: Int32) -> Bool
    /// Whether `pid` still exists.
    func isAlive(_ pid: Int32) -> Bool
}

/// `kill(2)`.
public struct POSIXSignaller: ProcessSignaller {
    /// The system signaller.
    public init() {}

    public func send(_ signal: GracefulSignal, to pid: Int32) -> Bool {
        pid > 1 && kill(pid, signal.signalNumber) == 0
    }

    public func isAlive(_ pid: Int32) -> Bool {
        pid > 1 && (kill(pid, 0) == 0 || errno == EPERM)
    }
}
