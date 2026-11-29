import CryptoKit
import Foundation

/// How Claude Code names its Keychain items on macOS (contract P4) [verify S1].
enum ClaudeKeychainNaming {
    /// The System default login's item; a managed profile never reads it.
    static let defaultService = "Claude Code-credentials"
    /// The Keychain account used when `$USER` isn't a plain name.
    static let fallbackAccount = "claude-code-user"

    /// `Claude Code-credentials-<first 8 hex of sha256(NFC(path))>`.
    static func service(forConfigDir path: String) -> String {
        let digest = SHA256.hash(data: Data(path.precomposedStringWithCanonicalMapping.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return defaultService + "-" + hex.prefix(8)
    }

    /// `$USER` when it is a plain name, else `claude-code-user`.
    static func accountName(environment: [String: String]) -> String {
        guard let user = environment["USER"], isPlainName(user) else { return fallbackAccount }
        return user
    }

    /// Every spelling of `configDir` Claude may have hashed, literal first, without duplicates.
    static func pathAliases(configDir: URL, home: URL) -> [String] {
        let bases = unique([configDir.path, realPath(configDir.path)].compactMap { $0 })
        let homes = unique([home.path, realPath(home.path)].compactMap { $0 }).filter { $0 != "/" }
        var spellings = bases
        for base in bases {
            for homePath in homes {
                guard let rest = relativePath(base, under: homePath) else { continue }
                spellings += ["~" + rest, "$HOME" + rest]
            }
        }
        return unique(spellings.flatMap { $0.hasSuffix("/") ? [$0] : [$0, $0 + "/"] })
    }

    private static func relativePath(_ path: String, under homePath: String) -> String? {
        if path == homePath { return "" }
        guard path.hasPrefix(homePath + "/") else { return nil }
        return String(path.dropFirst(homePath.count))
    }

    private static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }
}

// Foundation's resolvingSymlinksInPath maps /private/var back to /var, so it isn't the real path.
/// `realpath(3)` of `path`, or nil when it doesn't resolve.
func realPath(_ path: String) -> String? {
    guard let resolved = realpath(path, nil) else { return nil }
    defer { free(resolved) }
    return String(cString: resolved)
}

/// Whether `text` is non-empty and only `[a-zA-Z0-9._-]`.
func isPlainName(_ text: String) -> Bool {
    !text.isEmpty && text.utf8.allSatisfy { byte in
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "-"):
            true
        default:
            false
        }
    }
}
