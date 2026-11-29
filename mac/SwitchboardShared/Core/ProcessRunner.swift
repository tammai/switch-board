import Foundation

/// What a finished process left: exit status and both output streams.
public struct ProcessResult: Sendable, Equatable {
    /// The exit status (or the signal number for an uncaught signal).
    public let exitCode: Int32
    /// Everything written to stdout.
    public let stdout: Data
    /// Everything written to stderr.
    public let stderr: Data

    /// A result as a process would leave it.
    public init(exitCode: Int32, stdout: Data, stderr: Data) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }

    /// stdout as UTF-8 text.
    public var stdoutText: String { String(bytes: stdout, encoding: .utf8) ?? "" }
}

/// Runs external tools (`orca`, `git`, `osascript`); tests use a scripted fake.
public protocol ProcessRunner: Sendable {
    /// Runs `executable` to completion; `environment` nil inherits Switchboard's, else replaces it entirely.
    func run(_ executable: URL, arguments: [String], environment: [String: String]?) async throws -> ProcessResult
}

/// Runs real processes with Foundation's `Process`.
public struct SystemProcessRunner: ProcessRunner {
    /// A runner for real processes.
    public init() {}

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

        return try await withCheckedThrowingContinuation { continuation in
            // Both pipes are drained while the process runs; waiting first would deadlock once a pipe buffer fills.
            let group = DispatchGroup()
            let collected = OutputBox()
            for (pipe, isStdout) in [(out, true), (err, false)] {
                group.enter()
                DispatchQueue.global().async {
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    collected.set(data, stdout: isStdout)
                    group.leave()
                }
            }
            process.terminationHandler = { finished in
                group.notify(queue: .global()) {
                    continuation.resume(returning: ProcessResult(exitCode: finished.terminationStatus,
                                                                 stdout: collected.stdout,
                                                                 stderr: collected.stderr))
                }
            }
            do {
                try process.run()
            } catch {
                try? out.fileHandleForWriting.close()
                try? err.fileHandleForWriting.close()
                group.notify(queue: .global()) { continuation.resume(throwing: error) }
            }
        }
    }
}

private final class OutputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var out = Data()
    private var err = Data()

    func set(_ data: Data, stdout: Bool) {
        lock.withLock { if stdout { out = data } else { err = data } }
    }

    var stdout: Data { lock.withLock { out } }
    var stderr: Data { lock.withLock { err } }
}
