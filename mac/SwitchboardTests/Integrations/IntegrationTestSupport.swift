import Foundation
import Testing
@testable import SwitchboardShared

/// The contract's integration fixtures (`contract/fixtures/integrations/`).
let integrationFixtures = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("contract/fixtures/integrations", isDirectory: true)

/// A shell the `claude` function is tested in.
enum TestShell: String, CaseIterable, Sendable, CustomTestStringConvertible {
    case zsh, bash

    var testDescription: String { rawValue }

    /// The rc file the integration edits for this shell.
    var rcFile: String { self == .zsh ? ".zshrc" : ".bashrc" }

    /// Runs `script` without reading any startup file of the real machine.
    var command: (URL, [String]) {
        switch self {
        case .zsh: (URL(fileURLWithPath: "/bin/zsh"), ["-f", "-c"])
        case .bash: (URL(fileURLWithPath: "/bin/bash"), ["--noprofile", "--norc", "-c"])
        }
    }
}

/// The fish binary, when this machine has one.
let fishBinary: URL? = ["/opt/homebrew/bin/fish", "/usr/local/bin/fish", "/usr/bin/fish"]
    .map(URL.init(fileURLWithPath:))
    .first { FileManager.default.isExecutableFile(atPath: $0.path) }

extension TempHome {
    /// A folder of stub executables that is first on the test PATH.
    var stubBin: URL { url.appendingPathComponent("stub-bin", isDirectory: true) }

    /// The environment every test process gets: this home, the stub folder and the system tools; nothing else.
    func environment(_ extra: [String: String] = [:]) -> [String: String] {
        var env = ["HOME": url.path, "PATH": stubBin.path + ":/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8"]
        env.merge(extra) { _, new in new }
        return env
    }

    /// A stub `claude` that prints the CLAUDE_CONFIG_DIR it got and each argument on its own line.
    func installStubClaude() throws {
        let stub = stubBin.appendingPathComponent("claude")
        try FileManager.default.createDirectory(at: stubBin, withIntermediateDirectories: true)
        try Data("""
        #!/bin/sh
        printf 'dir=%s\\n' "${CLAUDE_CONFIG_DIR-<unset>}"
        for arg in "$@"; do printf 'arg=%s\\n' "$arg"; done

        """.utf8).write(to: stub)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
    }

    /// Creates a folder under the temp home and returns it.
    func folder(_ relativePath: String) throws -> URL {
        let folder = url.appendingPathComponent(relativePath, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Runs `script` in `shell`, in the temp home, after sourcing that shell's rc file.
    func runShell(_ shell: TestShell, _ script: String, env extra: [String: String] = [:]) async throws
        -> ProcessResult {
        let (executable, arguments) = shell.command
        let full = "cd \"$HOME\" || exit 90\n. \"$HOME/\(shell.rcFile)\"\n" + script
        return try await SystemProcessRunner().run(executable, arguments: arguments + [full],
                                                   environment: environment(extra))
    }

    /// Runs `command` with `/bin/sh -c`, feeding `input` on stdin (`$SB_INPUT`).
    func runPiped(_ command: String, input: String, env extra: [String: String] = [:]) async throws
        -> ProcessResult {
        var env = extra
        env["SB_INPUT"] = input
        return try await SystemProcessRunner().run(URL(fileURLWithPath: "/bin/sh"),
                                                   arguments: ["-c", "cd \"$HOME\" || exit 90\n"
                                                               + "printf '%s' \"$SB_INPUT\" | " + command],
                                                   environment: environment(env))
    }

    /// The text of a file under the temp home.
    func text(_ relativePath: String) throws -> String {
        try String(contentsOf: url.appendingPathComponent(relativePath), encoding: .utf8)
    }

    /// Whether a file or link exists under the temp home.
    func exists(_ relativePath: String) -> Bool {
        let path = url.appendingPathComponent(relativePath).path
        return FileManager.default.fileExists(atPath: path)
            || (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil
    }
}

/// Parses a JSON object file.
func jsonObject(_ url: URL) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
}

/// Parses a JSON object string.
func jsonObject(_ text: String) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
}

/// The same string, single-quoted for /bin/sh.
func shQuoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

/// Counts how many times `needle` occurs in `text`.
func occurrences(of needle: String, in text: String) -> Int { text.components(separatedBy: needle).count - 1 }

/// The IntegrationError `body` throws, nil when it doesn't throw one.
func integrationError(_ body: () throws -> Void) -> IntegrationError? {
    do {
        try body()
        return nil
    } catch {
        return error as? IntegrationError
    }
}
