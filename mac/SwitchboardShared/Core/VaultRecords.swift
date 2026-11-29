import Foundation
import GRDB

// Stored entities of docs/schema.md; columns follow contract/schema.sql (snake_case, no secrets).

/// Who owns an account.
public enum AccountOwner: String, Codable, Sendable {
    case system, switchboard, orca
}

/// A Claude account Switchboard lists (identity and labels only, never credentials).
public struct Account: Codable, Sendable, Equatable, Identifiable {
    /// The reserved id of the System default account.
    public static let systemId = "system"

    /// Generated id; `system` is reserved for System default.
    public var id: String
    /// Name shown in the menu (user or Orca label).
    public var label: String
    /// Hex colour, e.g. `#F97316`.
    public var color: String?
    /// Email from the profile identity or Orca.
    public var email: String?
    /// Claude account UUID from the profile identity.
    public var accountUuid: String?
    /// Organisation UUID; with `accountUuid` it identifies the account.
    public var orgUuid: String?
    /// Organisation name.
    public var orgName: String?
    /// Plan, `subscriptionType` refined by rate-limit tier (e.g. `max_20x`).
    public var plan: String?
    /// Who owns the account.
    public var owner: AccountOwner
    /// Orca's id when Orca owns the account.
    public var orcaAccountId: String?
    /// Hidden because Orca removed it; history is kept.
    public var removedInOrca: Bool
    /// When Switchboard first listed it.
    public var createdAt: Date
    /// Last change.
    public var updatedAt: Date
    /// Last sync from Orca.
    public var orcaSyncedAt: Date?
}

/// Status of a Claude Code profile folder.
public enum ProfileStatus: String, Codable, Sendable {
    case ready = "ok"
    case missing
    case needsSignIn = "needs_sign_in"
}

/// An account's Claude Code config dir.
public struct CodeProfile: Codable, Sendable, Equatable {
    /// The account this profile belongs to.
    public var accountId: String
    /// Absolute `CLAUDE_CONFIG_DIR` path.
    public var configDir: String
    /// Names linked from `~/.claude` into the profile.
    public var sharedLinks: [String]
    /// Whether `projects/` is shared so conversations resume across accounts.
    public var shareHistory: Bool
    /// Folder and sign-in state.
    public var status: ProfileStatus
    /// Last time the status was checked.
    public var lastVerifiedAt: Date?
}

/// Status of a Claude Desktop login snapshot.
public enum DesktopLoginStatus: String, Codable, Sendable {
    case ready = "ok"
    case needsRelogin = "needs_relogin"
    case needsUpdate = "needs_update"
}

/// An account's Claude Desktop snapshot.
public struct DesktopLogin: Codable, Sendable, Equatable {
    /// The account this snapshot belongs to.
    public var accountId: String
    /// Snapshot folder (0700).
    public var snapshotPath: String
    /// Snapshot state.
    public var status: DesktopLoginStatus
    /// Last time the status was checked.
    public var lastVerifiedAt: Date?
}

/// A surface Switchboard switches.
public enum Surface: String, Codable, Sendable {
    case code, desktop
}

/// What made the last switch.
public enum ChangedBy: String, Codable, Sendable {
    case switchboard, orca, widget, shortcut
}

/// The active account per surface.
public struct ActiveState: Codable, Sendable, Equatable {
    /// The surface.
    public var surface: Surface
    /// The active account.
    public var accountId: String
    /// When it became active.
    public var since: Date
    /// What switched it.
    public var changedBy: ChangedBy
}

/// Where usage figures came from.
public enum UsageSource: String, Codable, Sendable {
    case orca, statusline, endpoint
    case desktopToken = "desktop_token"
}

/// How trustworthy a usage snapshot is.
public enum UsageStatus: String, Codable, Sendable {
    case fresh = "ok"
    case stale, unknown
    case authError = "auth_error"
    case rateLimited = "rate_limited"
}

/// A model-scoped weekly limit.
public struct ScopedWeeklyUsage: Codable, Sendable, Equatable {
    /// Model display name.
    public var model: String
    /// Used percentage, 0–100.
    public var pct: Double?
    /// When the limit resets.
    public var resetsAt: Date?
}

/// One reading of an account's limits.
public struct UsageSnapshot: Codable, Sendable, Equatable {
    /// Row id; nil until stored.
    public var id: Int64?
    /// The account measured.
    public var accountId: String
    /// Where the figures came from.
    public var source: UsageSource
    /// 5-hour window used, 0–100.
    public var fiveHourPct: Double?
    /// 7-day window used, 0–100.
    public var sevenDayPct: Double?
    /// Model-scoped weekly limits.
    public var scopedWeekly: [ScopedWeeklyUsage]?
    /// JSON text as reported.
    public var extraUsage: String?
    /// When the 5-hour window resets.
    public var fiveHourResetsAt: Date?
    /// When the 7-day window resets.
    public var sevenDayResetsAt: Date?
    /// When the figures were read.
    public var fetchedAt: Date
    /// How trustworthy the figures are.
    public var status: UsageStatus
    /// The source payload as JSON text, redacted before it gets here.
    public var raw: String?
}

/// How a switch was carried out.
public enum SwitchVia: String, Codable, Sendable {
    case native, orca
}

/// How a switch ended.
public enum SwitchResult: String, Codable, Sendable {
    case succeeded = "ok"
    case failed, restored
}

/// One switch in the Activity log.
public struct SwitchEvent: Codable, Sendable, Equatable {
    /// Event id.
    public var id: String
    /// When the switch happened (column `at`).
    public var occurredAt: Date
    /// The surface switched.
    public var surface: Surface
    /// Native or through Orca.
    public var via: SwitchVia
    /// Account before the switch.
    public var fromAccountId: String?
    /// Account after the switch.
    public var toAccountId: String
    /// How it ended.
    public var result: SwitchResult
    /// Sessions restarted.
    public var restarted: Int
    /// Sessions left running on the old account.
    public var keptRunning: Int
    /// What went wrong; stored redacted.
    public var error: String?

    enum CodingKeys: String, CodingKey {
        case id, surface, via, fromAccountId, toAccountId, result, restarted, keptRunning, error
        case occurredAt = "at"
    }
}

/// An opt-in integration.
public enum IntegrationName: String, Codable, Sendable {
    case shell, vscode, statusline, hooks
}

/// Install state of an integration.
public struct Integration: Codable, Sendable, Equatable {
    /// The integration.
    public var name: IntegrationName
    /// Whether it is installed.
    public var installed: Bool
    /// Files it edited.
    public var files: [String]
    /// Backup taken at install, for uninstall.
    public var backupId: String?
    /// When it was installed.
    public var installedAt: Date?
}

// MARK: GRDB mapping (internal)

protocol VaultRecord: Codable, FetchableRecord, PersistableRecord, Sendable {}

extension VaultRecord {
    public static var databaseColumnDecodingStrategy: DatabaseColumnDecodingStrategy { .convertFromSnakeCase }
    public static var databaseColumnEncodingStrategy: DatabaseColumnEncodingStrategy { .convertToSnakeCase }

    public static func databaseJSONEncoder(for column: String) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        return encoder
    }

    public static func databaseJSONDecoder(for column: String) -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

extension Account: VaultRecord { public static let databaseTableName = "account" }
extension CodeProfile: VaultRecord { public static let databaseTableName = "code_profile" }
extension DesktopLogin: VaultRecord { public static let databaseTableName = "desktop_login" }
extension ActiveState: VaultRecord { public static let databaseTableName = "active_state" }
extension SwitchEvent: VaultRecord { public static let databaseTableName = "switch_event" }
extension Integration: VaultRecord { public static let databaseTableName = "integration" }

extension UsageSnapshot: VaultRecord {
    public static let databaseTableName = "usage_snapshot"

    public mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
