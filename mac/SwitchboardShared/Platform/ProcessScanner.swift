import Foundation

/// One process as the scan sees it: no arguments and no environment (contract SR2.1).
public struct ScannedProcess: Sendable, Equatable {
    /// Process id.
    public let pid: Int32
    /// Parent process id.
    public let ppid: Int32
    /// Controlling terminal, e.g. `ttys003`; nil when it has none.
    public let tty: String?
    /// Executable path (or name) as `ps` reports it.
    public let executable: String

    /// A scanned process.
    public init(pid: Int32, ppid: Int32, tty: String?, executable: String) {
        self.pid = pid
        self.ppid = ppid
        self.tty = tty
        self.executable = executable
    }

    /// Whether this is Claude Code (contract SR2.2) [verify S9].
    public var isClaude: Bool {
        (executable as NSString).lastPathComponent == "claude" || executable.contains("/claude/versions/")
    }
}

/// Lists running processes; tests use a scripted fake, never the real machine.
public protocol ProcessScanner: Sendable {
    /// Every process's pid, parent, tty and executable.
    func scan() async throws -> [ScannedProcess]
    /// A process's working folder, or nil when it can't be read.
    func workingDirectory(of pid: Int32) async -> String?
}

/// Scans with `ps` and `lsof` through a `ProcessRunner` [verify S9].
public struct PSProcessScanner: ProcessScanner {
    struct Failed: Error {}

    private let runner: any ProcessRunner

    /// A scanner running its tools through `runner`.
    public init(runner: any ProcessRunner) {
        self.runner = runner
    }

    public func scan() async throws -> [ScannedProcess] {
        let result = try await runner.run(URL(fileURLWithPath: "/bin/ps"),
                                          arguments: ["-axww", "-o", "pid=,ppid=,tty=,comm="], environment: nil)
        guard result.exitCode == 0 else { throw Failed() }
        return result.stdoutText.split(separator: "\n").compactMap(Self.parse)
    }

    public func workingDirectory(of pid: Int32) async -> String? {
        let arguments = ["-a", "-p", String(pid), "-d", "cwd", "-Fn"]
        guard let result = try? await runner.run(URL(fileURLWithPath: "/usr/sbin/lsof"), arguments: arguments,
                                                 environment: nil),
              result.exitCode == 0 else { return nil }
        let line = result.stdoutText.split(separator: "\n").first { $0.hasPrefix("n/") }
        return line.map { String($0.dropFirst()) }
    }

    // `pid ppid tty comm`, where comm (last) may hold spaces; `??` means no tty.
    private static func parse(_ line: Substring) -> ScannedProcess? {
        let fields = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
        guard fields.count == 4, let pid = Int32(fields[0]), let ppid = Int32(fields[1]) else { return nil }
        let executable = fields[3].trimmingCharacters(in: .whitespaces)
        guard !executable.isEmpty else { return nil }
        let tty = fields[2] == "??" ? nil : String(fields[2])
        return ScannedProcess(pid: pid, ppid: ppid, tty: tty, executable: executable)
    }
}
