import Foundation

// `cd '<cwd>' && env CLAUDE_CONFIG_DIR='<dir>' claude --resume '<id>'` (contract SR3.5).
enum ResumeCommand {
    // nil when a value could be misread: an unsafe character, a backslash (fish reads `\'` and `\\` inside single
    // quotes, so no quoting is safe for both fish and sh), a relative folder or config dir, or a session id that
    // looks like an option.
    static func make(sessionId: String, cwd: String?, configDir: String?) -> String? {
        let values = [sessionId, cwd, configDir].compactMap { $0 }
        guard !sessionId.hasPrefix("-"),
              !values.contains(where: { hasUnsafeCharacter($0) || $0.contains("\\") }) else { return nil }
        guard [cwd, configDir].allSatisfy({ $0?.hasPrefix("/") ?? true }) else { return nil }
        let account = configDir.map { "env CLAUDE_CONFIG_DIR=" + quoted($0) } ?? "env -u CLAUDE_CONFIG_DIR"
        let resume = account + " claude --resume " + quoted(sessionId)
        return cwd.map { "cd " + quoted($0) + " && " + resume } ?? resume
    }

    // With no backslash inside, `'…'` with `'\''` for each quote reads the same in sh, bash, zsh and fish.
    private static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
