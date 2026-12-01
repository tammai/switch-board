import Foundation

/// Runs a process like `SystemProcessRunner` (`orca`, and the doctor's `claude --version`), and sends it SIGTERM
/// (nothing harder) when its task is cancelled.
/// It returns once the process has exited and its output has ended, or 1 s after the exit if something it started
/// (say, an app it launched) keeps the pipes open. Lives here because only `orca` calls need this so far
/// (contract B2.1); it belongs in Core once another caller does.
public struct TerminatingProcessRunner: ProcessRunner {
    /// How long output may keep coming after the process exited.
    let drainGrace: TimeInterval

    /// A runner whose processes stop when their task is cancelled.
    public init() {
        drainGrace = 1
    }

    init(drainGrace: TimeInterval) {
        self.drainGrace = drainGrace
    }

    public func run(_ executable: URL, arguments: [String], environment: [String: String]?) async throws
        -> ProcessResult {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment { process.environment = environment }
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        let handle = ProcessHandle(process)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let run = RunState(out: out.fileHandleForReading, err: err.fileHandleForReading,
                                   continuation: continuation)
                // Read as data arrives, never blocking a thread on a pipe another process may hold open forever.
                for (reader, isStdout) in [(out.fileHandleForReading, true), (err.fileHandleForReading, false)] {
                    reader.readabilityHandler = { file in
                        let data = file.availableData
                        if data.isEmpty {
                            // At end of file the handler keeps firing; stop it after the first time.
                            file.readabilityHandler = nil
                            run.ended(stdout: isStdout)
                        } else {
                            run.append(data, stdout: isStdout)
                        }
                    }
                }
                process.terminationHandler = { finished in
                    run.exited(finished.terminationStatus)
                    DispatchQueue.global().asyncAfter(deadline: .now() + drainGrace) { run.finish() }
                }
                do {
                    try handle.launch()
                } catch {
                    run.fail(error)
                }
            }
        } onCancel: {
            handle.cancel()
        }
    }
}

/// Starts a process unless its task was already cancelled, and terminates it on cancellation.
private final class ProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private let process: Process
    private var cancelled = false
    private var started = false

    init(_ process: Process) { self.process = process }

    func launch() throws {
        try lock.withLock {
            if cancelled { throw CancellationError() }
            try process.run()
            started = true
        }
    }

    func cancel() {
        lock.withLock {
            cancelled = true
            if started, process.isRunning { process.terminate() }
        }
    }
}

/// Collects output and resumes once: after the exit with both streams ended, or when `finish` forces it.
private final class RunState: @unchecked Sendable {
    private let lock = NSLock()
    private let readers: [FileHandle]
    private var continuation: CheckedContinuation<ProcessResult, any Error>?
    private var out = Data()
    private var err = Data()
    private var outEnded = false
    private var errEnded = false
    private var status: Int32?

    init(out: FileHandle, err: FileHandle, continuation: CheckedContinuation<ProcessResult, any Error>) {
        readers = [out, err]
        self.continuation = continuation
    }

    func append(_ data: Data, stdout: Bool) {
        lock.withLock { if stdout { out.append(data) } else { err.append(data) } }
    }

    func ended(stdout: Bool) {
        let done = lock.withLock {
            if stdout { outEnded = true } else { errEnded = true }
            return outEnded && errEnded && status != nil
        }
        if done { finish() }
    }

    func exited(_ code: Int32) {
        let done = lock.withLock {
            status = code
            return outEnded && errEnded
        }
        if done { finish() }
    }

    /// Resumes with what was collected, if the process has exited and nothing resumed yet.
    func finish() {
        let resumed: (CheckedContinuation<ProcessResult, any Error>, ProcessResult)? = lock.withLock {
            guard let status, let waiting = continuation else { return nil }
            continuation = nil
            return (waiting, ProcessResult(exitCode: status, stdout: out, stderr: err))
        }
        guard let (waiting, result) = resumed else { return }
        closeReaders()
        waiting.resume(returning: result)
    }

    func fail(_ error: any Error) {
        let waiting = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        closeReaders()
        waiting?.resume(throwing: error)
    }

    private func closeReaders() {
        for reader in readers {
            reader.readabilityHandler = nil
            try? reader.close()
        }
    }
}
