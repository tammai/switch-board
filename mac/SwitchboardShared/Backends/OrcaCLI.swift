import Foundation

/// Why talking to Orca failed; every case means "don't trust Orca right now" (contract/orca.md §7).
public enum OrcaError: Error, Equatable, Sendable {
    /// No answer within the timeout; the process was sent SIGTERM.
    case timedOut
    /// The executable couldn't be started.
    case launchFailed
    /// stdout wasn't the JSON envelope, or a field was missing or mistyped.
    case unparsable
    /// Orca's app isn't running or its runtime isn't reachable.
    case appNotRunning
    /// Refused before running `orca`: not an Orca account, or an id that isn't a UUID.
    case refused
    /// A non-zero exit or `ok: false`, with the envelope's error code and message when it had them.
    case failed(code: String?, message: String?)
    /// A version older than the minimum supported one, or one that doesn't parse.
    case unsupportedVersion(String)
}

/// Runs the `orca` CLI with a timeout and checks its JSON envelope (contract B2).
public struct OrcaCLI: Sendable {
    /// The `orca` executable.
    public let executable: URL
    let log: AppLog
    private let runner: any ProcessRunner
    private let timeout: Duration

    /// A CLI at `executable`; every call fails with `timedOut` after `timeout`.
    public init(executable: URL, runner: any ProcessRunner, timeout: Duration = .seconds(5),
                log: AppLog = AppLog(category: "orca")) {
        self.executable = executable
        self.runner = runner
        self.timeout = timeout
        self.log = log
    }

    /// Runs `orca <arguments>` and returns stdout when the exit status is 0 and the envelope says `ok: true`.
    func run(_ arguments: [String]) async throws -> Data {
        let command = arguments.prefix(2).joined(separator: " ")
        // An earlier call that was given up on (timed out or cancelled) and still runs means orca is stuck; starting
        // another would only pile up stuck processes, one more per poll.
        guard let call = StuckCalls.shared.begin(executable.path) else {
            log.error("orca \(command): an earlier call that was given up on hasn't ended; not starting another")
            throw OrcaError.timedOut
        }
        let result: ProcessResult
        do {
            result = try await Self.withTimeout(timeout,
                                                onAbandon: { StuckCalls.shared.markAbandoned(call) },
                                                onEnd: { StuckCalls.shared.end(call) },
                                                body: { [runner, executable] in
                try await runner.run(executable, arguments: arguments, environment: nil)
            })
        } catch OrcaError.timedOut {
            log.error("orca \(command): no answer within the timeout")
            throw OrcaError.timedOut
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            log.error("orca \(command): could not start")
            throw OrcaError.launchFailed
        }
        guard let head = try? JSONDecoder().decode(EnvelopeHead.self, from: result.stdout) else {
            log.error("orca \(command): output is not the JSON envelope (exit \(result.exitCode))")
            throw OrcaError.unparsable
        }
        if head.succeeded, result.exitCode == 0 { return result.stdout }
        // Redacted where the error is made, so no UI, notification or widget showing it can leak a token.
        let code = head.error?.code.map(Redaction.redact)
        let message = head.error?.message.map(Redaction.redact)
        log.error("orca \(command) failed: exit \(result.exitCode), \(code ?? "no code"): \(message ?? "")")
        throw OrcaError.failed(code: code, message: message)
    }

    /// Decodes the envelope's `result` as `type`.
    func decode<Result: Decodable>(_ type: Result.Type, from stdout: Data) throws -> Result {
        do {
            return try JSONDecoder().decode(Envelope<Result>.self, from: stdout).result
        } catch {
            throw OrcaError.unparsable
        }
    }

    /// The first of `body` and the timeout to finish wins. The caller never waits on `body` past the timeout, even if
    /// it ignores cancellation (a child that keeps the output pipe open); it is cancelled, which terminates `orca`.
    /// `onAbandon` runs when the caller stops waiting (the timeout won, or the caller was cancelled) before `body`
    /// ended; `onEnd` runs once `body` has really finished.
    static func withTimeout<Value: Sendable>(_ timeout: Duration,
                                             onAbandon: @escaping @Sendable () -> Void = {},
                                             onEnd: @escaping @Sendable () -> Void = {},
                                             body: @escaping @Sendable () async throws -> Value) async throws
        -> Value {
        let first = FirstOutcome<Value>()
        let work = Task { try await body() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                first.install(continuation)
                let timer = Task {
                    try? await Task.sleep(for: timeout)
                    guard !Task.isCancelled else { return }
                    if first.finish(.failure(OrcaError.timedOut)) { onAbandon() }
                    work.cancel()
                }
                Task {
                    let outcome = await work.result
                    timer.cancel()
                    onEnd()
                    first.finish(outcome)
                }
            }
        } onCancel: {
            if first.finish(.failure(CancellationError())) { onAbandon() }
            work.cancel()
        }
    }
}

private struct EnvelopeHead: Decodable {
    struct Failure: Decodable {
        let code: String?
        let message: String?
    }

    let succeeded: Bool
    let error: Failure?

    private enum CodingKeys: String, CodingKey {
        case succeeded = "ok"
        case error
    }
}

private struct Envelope<Result: Decodable>: Decodable {
    let result: Result
}

/// Resumes a continuation once, with whichever outcome arrives first, even if it arrives before the continuation.
private final class FirstOutcome<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, any Error>?
    private var outcome: Result<Value, any Error>?

    func install(_ continuation: CheckedContinuation<Value, any Error>) {
        lock.lock()
        if let outcome {
            lock.unlock()
            continuation.resume(with: outcome)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    /// Returns whether this outcome was the first.
    @discardableResult
    func finish(_ result: Result<Value, any Error>) -> Bool {
        lock.lock()
        guard outcome == nil else {
            lock.unlock()
            return false
        }
        outcome = result
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(with: result)
        return true
    }
}

/// Calls per executable that are still running, and which of them the caller abandoned.
private final class StuckCalls: @unchecked Sendable {
    static let shared = StuckCalls()

    private let lock = NSLock()
    private var calls: [String: [UUID: Bool]] = [:]

    /// Registers a call, or returns nil while an abandoned call to the same executable is still running.
    func begin(_ executable: String) -> (executable: String, id: UUID)? {
        lock.withLock {
            if calls[executable]?.values.contains(true) == true { return nil }
            let id = UUID()
            calls[executable, default: [:]][id] = false
            return (executable, id)
        }
    }

    func markAbandoned(_ call: (executable: String, id: UUID)) {
        lock.withLock {
            if calls[call.executable]?[call.id] != nil { calls[call.executable]?[call.id] = true }
        }
    }

    func end(_ call: (executable: String, id: UUID)) {
        lock.withLock {
            calls[call.executable]?[call.id] = nil
            if calls[call.executable]?.isEmpty == true { calls[call.executable] = nil }
        }
    }
}
