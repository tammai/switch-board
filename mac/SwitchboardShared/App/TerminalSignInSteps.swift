import Foundation

/// *Add account…*'s outside steps: a Terminal window running `claude` on the new profile, and its identity file.
/// [verify S9/S11] for the real Terminal window.
struct TerminalSignInSteps: AddAccountSteps {
    enum Failure: Error {
        case unsafePath, terminal
    }

    let terminals: any TerminalController

    func openSignInTerminal(configDir: URL) async throws {
        guard let command = Self.command(configDir: configDir.path) else { throw Failure.unsafePath }
        guard await terminals.openWindow(running: command) == .done else { throw Failure.terminal }
    }

    func readIdentity(configDir: URL) async -> IdentityReading {
        ProfileIdentityReader.read(configDir: configDir)
    }

    /// `env CLAUDE_CONFIG_DIR='<path>' claude`, quoted as `ResumeCommand` quotes: nil for a relative path or one with
    /// a backslash or an unsafe character, since no quoting reads the same in fish and sh then.
    static func command(configDir path: String) -> String? {
        guard path.hasPrefix("/"), !path.contains("\\"), !hasUnsafeCharacter(path) else { return nil }
        return "env CLAUDE_CONFIG_DIR='" + path.replacingOccurrences(of: "'", with: "'\\''") + "' claude"
    }
}
