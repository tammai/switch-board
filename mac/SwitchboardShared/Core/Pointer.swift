import Foundation

/// What the pointer file selects for new `claude` launches.
public enum PointerTarget: Sendable, Equatable {
    /// Empty or missing: the user's own `~/.claude`.
    case systemDefault
    /// A profile's `CLAUDE_CONFIG_DIR`.
    case profile(URL)
    /// Content that isn't one absolute path; never treated as an account (fail safe).
    case invalid
}

/// Why a pointer write was refused.
public enum PointerError: Error, Equatable {
    /// The path is relative or contains a newline or NUL.
    case invalidPath
    /// The pointer folder or file couldn't be written.
    case ioFailure
}

/// The active Claude Code profile pointer, `~/.switchboard/active-claude-config-dir` (contract C4).
public struct Pointer: Sendable {
    private let root: FileSystemRoot

    /// The pointer under `root`.
    public init(root: FileSystemRoot) {
        self.root = root
    }

    /// Reads the current target; a single trailing newline written by hand is tolerated.
    public func read() -> PointerTarget {
        guard FileManager.default.fileExists(atPath: root.pointerFile.path) else { return .systemDefault }
        // Present but unreadable is unknown, never System default (contract C4.2).
        guard let data = try? Data(contentsOf: root.pointerFile),
              let text = String(data: data, encoding: .utf8) else { return .invalid }
        if text.allSatisfy(\.isWhitespace) { return .systemDefault }
        let path = text.unicodeScalars.last == "\n" ? String(text.unicodeScalars.dropLast()) : text
        guard Self.isValid(path) else { return .invalid }
        return .profile(URL(fileURLWithPath: path))
    }

    /// Atomically points new launches at `configDir`; nil selects System default.
    public func write(configDir: URL?) throws {
        // One spelling per profile: no trailing slash, no dot segments (Claude hashes the path it is given).
        let path = configDir?.standardizedFileURL.path ?? ""
        if configDir != nil, !Self.isValid(path) { throw PointerError.invalidPath }
        let folder = root.switchboardDir
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try SafeFS.atomicWrite(Data(path.utf8), to: root.pointerFile, permissions: 0o600)
        } catch {
            throw PointerError.ioFailure
        }
    }

    private static func isValid(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.unicodeScalars.contains { $0 == "\n" || $0 == "\r" || $0 == "\u{0}" }
    }
}
