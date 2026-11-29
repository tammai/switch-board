import Foundation

// Shapes of `orca status --json` and `orca account list --json` (contract/orca.md §2, §3, §6). Every decoder is
// strict where a wrong value could move the pointer or hide an account, and lossy only for usage blocks.

/// A dotted Orca version such as `1.4.281`.
public struct OrcaVersion: Comparable, Sendable, CustomStringConvertible {
    /// The only version whose CLI shapes were observed (contract/orca.md §1) **[verify S10]**.
    public static let minimumSupported = OrcaVersion(parts: [1, 4, 281])

    let parts: [Int]

    /// Parses 2 to 4 dot-separated decimal numbers; anything else is nil (unknown, so unsupported).
    public init?(_ text: String) {
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...4).contains(pieces.count) else { return nil }
        var parts: [Int] = []
        for piece in pieces {
            guard !piece.isEmpty, piece.count <= 9, piece.allSatisfy({ ("0"..."9").contains($0) }),
                  let number = Int(piece) else { return nil }
            parts.append(number)
        }
        self.parts = parts
    }

    init(parts: [Int]) { self.parts = parts }

    public var description: String { parts.map(String.init).joined(separator: ".") }

    public static func == (lhs: OrcaVersion, rhs: OrcaVersion) -> Bool { compare(lhs, rhs) == 0 }

    public static func < (lhs: OrcaVersion, rhs: OrcaVersion) -> Bool { compare(lhs, rhs) < 0 }

    private static func compare(_ lhs: OrcaVersion, _ rhs: OrcaVersion) -> Int {
        for index in 0..<max(lhs.parts.count, rhs.parts.count) {
            let left = index < lhs.parts.count ? lhs.parts[index] : 0
            let right = index < rhs.parts.count ? rhs.parts[index] : 0
            if left != right { return left < right ? -1 : 1 }
        }
        return 0
    }
}

/// The fields of `orca status --json` → `result` that decide "running".
struct OrcaStatusResult: Decodable {
    struct App: Decodable {
        let running: Bool
    }

    struct Runtime: Decodable {
        let reachable: Bool
        let appVersion: String
    }

    let app: App
    let runtime: Runtime
}

/// A managed Claude account in Orca: identity and profile home only.
public struct OrcaAccount: Sendable, Equatable, Decodable {
    /// Orca's account id (what `select` takes).
    public let id: String
    /// The login's email; several accounts may share it.
    public let email: String
    /// Organisation UUID.
    public let organizationUuid: String?
    /// Organisation name.
    public let organizationName: String?
    /// The account's `CLAUDE_CONFIG_DIR`: absolute, one line, no dot segments, no repeated or trailing slash.
    public let home: String

    private enum CodingKeys: String, CodingKey {
        case id, email, organizationUuid, organizationName, home
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        email = try container.decode(String.self, forKey: .email)
        organizationUuid = try container.decodeIfPresent(String.self, forKey: .organizationUuid)
        organizationName = try container.decodeIfPresent(String.self, forKey: .organizationName)
        home = try Self.standardHome(container.decode(String.self, forKey: .home), container: container)
    }

    /// The home becomes the pointer's content and a unique config dir, so it must be absolute, on one line, without
    /// `.` or `..` segments, and spelled one way (no repeated or trailing slashes).
    private static func standardHome(_ text: String, container: KeyedDecodingContainer<CodingKeys>) throws -> String {
        guard let home = standardPath(text) else {
            throw DecodingError.dataCorruptedError(forKey: .home, in: container, debugDescription: "home not usable")
        }
        return home
    }

    /// `text` in the one spelling homes are stored in, or nil when it isn't a usable absolute path.
    static func standardPath(_ text: String) -> String? {
        let segments = text.split(separator: "/", omittingEmptySubsequences: true)
        guard text.hasPrefix("/"), !segments.isEmpty, !segments.contains(where: { $0 == "." || $0 == ".." }),
              !text.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" || $0 == "\u{0}" }) else {
            return nil
        }
        return "/" + segments.joined(separator: "/")
    }
}

/// Orca's Claude accounts, its host selection and its usage blocks, from the unfiltered `orca account list --json`.
public struct OrcaAccountList: Sendable {
    /// The managed accounts, in Orca's order.
    public let accounts: [OrcaAccount]
    /// Orca's host selection: `activeAccountIdsByRuntime.host`, else `activeAccountId`; unknown with neither key.
    public let selection: OrcaSelection
    /// `systemDefaultHome`: the System default's config dir, when Orca gave one.
    let systemDefaultHome: String?
    let rateLimits: OrcaRateLimits?

    /// The selected Orca account's id; nil for System default or an unknown selection.
    public var activeAccountId: String? {
        if case .account(let id) = selection { id } else { nil }
    }

    /// Parses the command's stdout; anything but the full shape throws `unparsable` (contract B4.1).
    public static func parse(_ stdout: Data) throws -> OrcaAccountList {
        let envelope: ListEnvelope
        do {
            envelope = try JSONDecoder().decode(ListEnvelope.self, from: stdout)
        } catch {
            throw OrcaError.unparsable
        }
        guard envelope.succeeded else { throw OrcaError.unparsable }
        let result = envelope.result
        let claude = result.claude
        return OrcaAccountList(accounts: claude.accounts, selection: claude.selection,
                               systemDefaultHome: claude.systemDefaultHome, rateLimits: result.rateLimits?.value)
    }

    fileprivate struct ListResult: Decodable {
        let claude: ClaudeSection
        let rateLimits: Lossy<OrcaRateLimits>?
    }
}

/// `result.claude`: the accounts and the host selection.
private struct ClaudeSection: Decodable {
    let accounts: [OrcaAccount]
    let selection: OrcaSelection
    let systemDefaultHome: String?

    private enum CodingKeys: String, CodingKey {
        case accounts, activeAccountId, activeAccountIdsByRuntime, systemDefaultHome
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accounts = try container.decode([OrcaAccount].self, forKey: .accounts)
        // Compared with account homes, so spelled the same way.
        systemDefaultHome = try container.decodeIfPresent(String.self, forKey: .systemDefaultHome)
            .flatMap(OrcaAccount.standardPath)
        // An absent key is unknown, never System default: only an explicit null means System default.
        let byRuntime = try container.decodeIfPresent(SelectionByRuntime.self, forKey: .activeAccountIdsByRuntime)
        let active = try container.decodeIfPresent(String.self, forKey: .activeAccountId)
        if let host = byRuntime?.host {
            selection = host
        } else {
            selection = container.contains(.activeAccountId) ? OrcaSelection(active) : .unknown
        }
    }
}

private struct ListEnvelope: Decodable {
    let succeeded: Bool
    let result: OrcaAccountList.ListResult

    private enum CodingKeys: String, CodingKey {
        case succeeded = "ok"
        case result
    }
}

/// `activeAccountIdsByRuntime`; only the host's selection matters on macOS. `host` is nil when the key is absent.
private struct SelectionByRuntime: Decodable {
    let host: OrcaSelection?

    private enum CodingKeys: String, CodingKey {
        case host
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let value = try container.decodeIfPresent(String.self, forKey: .host)
        host = container.contains(.host) ? OrcaSelection(value) : nil
    }
}

/// `result.rateLimits`: the selected login's block and one per account not selected.
struct OrcaRateLimits: Decodable, Sendable {
    struct Inactive: Decodable, Sendable {
        let accountId: String
        let rateLimits: Lossy<OrcaUsageBlock>
    }

    let claude: Lossy<OrcaUsageBlock>?
    let inactiveClaudeAccounts: [Lossy<Inactive>]?
}

/// One `rateLimits` block (contract/orca.md §6).
struct OrcaUsageBlock: Decodable, Sendable {
    struct Window: Decodable, Sendable {
        let usedPercent: Double?
        let resetsAt: OrcaTime?
    }

    struct Metadata: Decodable, Sendable {
        let authProvenance: String?
        let failureKind: String?
    }

    let session: Window?
    let weekly: Window?
    let fableWeekly: Window?
    let extraUsage: RawJSON?
    let planType: String?
    let status: String?
    let updatedAt: OrcaTime?
    let usageMetadata: Metadata?
    /// The whole block as received, for `UsageSnapshot.raw` (redacted by the Vault).
    let raw: RawJSON

    private enum CodingKeys: String, CodingKey {
        case session, weekly, fableWeekly, extraUsage, planType, status, updatedAt, usageMetadata
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        session = try container.decodeIfPresent(Window.self, forKey: .session)
        weekly = try container.decodeIfPresent(Window.self, forKey: .weekly)
        fableWeekly = try container.decodeIfPresent(Window.self, forKey: .fableWeekly)
        extraUsage = try container.decodeIfPresent(RawJSON.self, forKey: .extraUsage)
        planType = try container.decodeIfPresent(String.self, forKey: .planType)
        status = try container.decodeIfPresent(String.self, forKey: .status)
        updatedAt = try container.decodeIfPresent(OrcaTime.self, forKey: .updatedAt)
        usageMetadata = try container.decodeIfPresent(Metadata.self, forKey: .usageMetadata)
        raw = try RawJSON(from: decoder)
    }
}

/// A time as epoch seconds, epoch milliseconds (above 10¹¹) or ISO 8601 text.
struct OrcaTime: Decodable, Sendable {
    let date: Date

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Double.self) {
            guard number.isFinite, number >= 0 else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "time out of range")
            }
            date = Date(timeIntervalSince1970: number > 100_000_000_000 ? number / 1000 : number)
            return
        }
        let text = try container.decode(String.self)
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let parsed = plain.date(from: text) ?? fractional.date(from: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "time not ISO 8601")
        }
        date = parsed
    }
}

/// Decodes `Value`, or nil when it doesn't fit, so one bad usage block can't spoil the account list.
struct Lossy<Value: Decodable & Sendable>: Decodable, Sendable {
    let value: Value?

    init(from decoder: any Decoder) throws {
        value = try? Value(from: decoder)
    }
}

/// Any JSON value, kept to store it as text.
struct RawJSON: Decodable, Sendable {
    let value: JSONValue

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            value = .null
        } else if let bool = try? container.decode(Bool.self) {
            value = .bool(bool)
        } else if let integer = try? container.decode(Int64.self) {
            value = .integer(integer)
        } else if let number = try? container.decode(Double.self) {
            value = .number(number)
        } else if let string = try? container.decode(String.self) {
            value = .string(string)
        } else if let array = try? container.decode([RawJSON].self) {
            value = .array(array.map(\.value))
        } else {
            value = .object(try container.decode([String: RawJSON].self).mapValues(\.value))
        }
    }

    /// Compact JSON text with sorted keys.
    var text: String? {
        guard let data = try? JSONSerialization.data(withJSONObject: value.foundation,
                                                     options: [.sortedKeys, .fragmentsAllowed]) else { return nil }
        return String(bytes: data, encoding: .utf8)
    }
}

/// Which login Orca has selected for Claude on this host.
public enum OrcaSelection: Sendable, Equatable {
    /// `null`: the provider's own sign-in.
    case systemDefault
    /// An Orca account, by Orca's id.
    case account(String)
    /// The list didn't say; nothing may be inferred from it.
    case unknown

    init(_ id: String?) {
        self = id.map { .account($0) } ?? .systemDefault
    }
}
