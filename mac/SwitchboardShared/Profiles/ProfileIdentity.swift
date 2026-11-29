import Foundation

/// Who signed in to a profile, from its `.claude.json` (contract P3).
struct ProfileIdentity: Equatable, Sendable {
    var accountUuid: String
    var email: String?
    var orgUuid: String?
    var orgName: String?
}

/// The result of reading a profile's identity.
enum IdentityReading: Equatable, Sendable {
    case signedIn(ProfileIdentity)
    case notSignedIn
    /// The file or its shape isn't what Claude Code is known to write; never treated as an account.
    case unknown
}

/// Reads `<configDir>/.claude.json` → `oauthAccount` [verify S1].
enum ProfileIdentityReader {
    /// Larger than any `.claude.json` Claude Code writes; a bigger file is not read into memory.
    static let maxBytes = 64 << 20

    static func read(configDir: URL) -> IdentityReading {
        let path = configDir.appendingPathComponent(".claude.json").path
        // O_NONBLOCK so a FIFO can't block the open; the checks run on the descriptor actually read.
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return errno == ENOENT || errno == ENOTDIR ? .notSignedIn : .unknown }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= maxBytes,
              let data = try? handle.readToEnd() ?? Data() else { return .unknown }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .unknown }
        guard let value = root["oauthAccount"], !(value is NSNull) else { return .notSignedIn }
        guard let account = value as? [String: Any],
              let accountUuid = account["accountUuid"] as? String, !accountUuid.isEmpty,
              case .some(let email) = optionalString(account["emailAddress"]),
              case .some(let orgUuid) = optionalString(account["organizationUuid"]),
              case .some(let orgName) = optionalString(account["organizationName"])
        else { return .unknown }
        return .signedIn(ProfileIdentity(accountUuid: accountUuid, email: email, orgUuid: orgUuid, orgName: orgName))
    }

    /// `.some(nil)` for an absent, `null` or empty key, `.some(text)` for a string, `nil` for any other shape.
    private static func optionalString(_ value: Any?) -> String?? {
        switch value {
        case nil, is NSNull: .some(nil)
        case let text as String: .some(text.isEmpty ? nil : text)
        default: nil
        }
    }
}
