import Foundation
import GRDB

/// Why the Vault refused a write.
public enum VaultError: Error, Equatable {
    /// A field held a token-like string (constitution II); nothing was written.
    case secretRejected
    /// Another account already has this account UUID + organisation.
    case duplicateAccount
    /// The record breaks a store rule (a value out of range, an unknown account); nothing was written.
    case invalidRecord
    /// The store file couldn't be opened, created or written.
    case storageFailed
}

/// The SQLite store (GRDB) for accounts, profiles, usage, switches, integrations and settings; holds no secrets.
public actor Vault {
    private let queue: DatabaseQueue

    /// Opens (creating if needed) the store at `databaseURL` and runs its migrations.
    public init(databaseURL: URL) throws {
        let folder = databaseURL.deletingLastPathComponent()
        let queue: DatabaseQueue
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            queue = try DatabaseQueue(path: databaseURL.path)
        } catch {
            throw VaultError.storageFailed
        }
        try self.init(queue: queue)
    }

    /// A throwaway store in memory.
    public static func inMemory() throws -> Vault {
        try Vault(queue: DatabaseQueue())
    }

    private init(queue: DatabaseQueue) throws {
        self.queue = queue
        do {
            try Self.migrator.migrate(queue)
        } catch {
            throw VaultError.storageFailed
        }
    }

    // MARK: Accounts

    /// Accounts in creation order; accounts removed in Orca only when asked.
    func accounts(includingRemoved: Bool = false) throws -> [Account] {
        try read { database in
            var request = Account.order(Column("created_at"), Column("id"))
            if !includingRemoved { request = request.filter(Column("removed_in_orca") == false) }
            return try request.fetchAll(database)
        }
    }

    /// The account with `id`, if any.
    func account(id: String) throws -> Account? {
        try read { try Account.fetchOne($0, key: id) }
    }

    /// Inserts or updates an account; a second account with the same account UUID + organisation is refused.
    func save(_ account: Account) throws {
        try write(account) { try account.save($0) }
    }

    /// Stores an adopted account and its profile, and first takes the account UUID from each of `releasing` (hidden
    /// rows of the same login, by id), in one transaction: all of it is stored or none (contract K5.3). A row no
    /// longer hidden keeps its UUID, so the account is then refused as `duplicateAccount`.
    func adopt(_ account: Account, profile: CodeProfile, releasing hidden: [Account]) throws {
        let ids = hidden.map(\.id)
        try write((account, profile)) { [ids] database in
            for id in ids {
                try database.execute(
                    sql: "UPDATE account SET account_uuid = NULL, updated_at = ? WHERE id = ? AND removed_in_orca = 1",
                    arguments: [account.updatedAt, id])
            }
            try account.save(database)
            try profile.save(database)
        }
    }

    // MARK: Profiles and logins

    /// Every Claude Code profile.
    func codeProfiles() throws -> [CodeProfile] {
        try read { try CodeProfile.order(Column("account_id")).fetchAll($0) }
    }

    /// The Claude Code profile of an account, if any.
    func codeProfile(accountId: String) throws -> CodeProfile? {
        try read { try CodeProfile.fetchOne($0, key: accountId) }
    }

    /// Inserts or updates a Claude Code profile.
    func save(_ profile: CodeProfile) throws {
        try write(profile) { try profile.save($0) }
    }

    /// The Claude Desktop login of an account, if any.
    func desktopLogin(accountId: String) throws -> DesktopLogin? {
        try read { try DesktopLogin.fetchOne($0, key: accountId) }
    }

    /// Inserts or updates a Claude Desktop login.
    func save(_ login: DesktopLogin) throws {
        try write(login) { try login.save($0) }
    }

    // MARK: Active state

    /// The active account on a surface, if one was recorded.
    func activeState(_ surface: Surface) throws -> ActiveState? {
        try read { try ActiveState.fetchOne($0, key: surface.rawValue) }
    }

    /// Records the active account on a surface.
    func save(_ state: ActiveState) throws {
        try write(state) { try state.save($0) }
    }

    /// Forgets the active account on a surface (a Desktop signed out by *Sign in another account*, D3.5).
    func clearActiveState(_ surface: Surface) throws {
        try write(surface.rawValue) { _ = try ActiveState.deleteOne($0, key: surface.rawValue) }
    }

    // MARK: Usage

    /// Stores a usage reading (its payload texts redacted) and returns it with its id.
    @discardableResult
    func append(_ snapshot: UsageSnapshot) throws -> UsageSnapshot {
        var redacted = snapshot
        redacted.raw = snapshot.raw.map(Self.redactedJSONText)
        redacted.extraUsage = snapshot.extraUsage.map(Self.redactedJSONText)
        return try write(redacted) { [redacted] database in
            var stored = redacted
            stored.id = nil
            try stored.insert(database)
            return stored
        }
    }

    /// The newest usage reading of an account, from `source` when one is named.
    func latestUsage(accountId: String, source: UsageSource? = nil) throws -> UsageSnapshot? {
        try read { database in
            var request = UsageSnapshot.filter(Column("account_id") == accountId)
            if let source { request = request.filter(Column("source") == source.rawValue) }
            return try request.order(Column("fetched_at").desc, Column("id").desc).fetchOne(database)
        }
    }

    /// An account's usage readings since `since`, oldest first.
    func usageHistory(accountId: String, since: Date) throws -> [UsageSnapshot] {
        try read { database in
            try UsageSnapshot.filter(Column("account_id") == accountId && Column("fetched_at") >= since)
                .order(Column("fetched_at"), Column("id")).fetchAll(database)
        }
    }

    // MARK: Switch log

    /// Records a switch; its error text is stored redacted.
    func append(_ event: SwitchEvent) throws {
        var redacted = event
        redacted.error = event.error.map(Redaction.redact)
        try write(redacted) { [redacted] in try redacted.insert($0) }
    }

    /// The newest successful switch on `surface`, however many other events came after it.
    func newestSucceededSwitch(surface: Surface) throws -> SwitchEvent? {
        try read { database in
            try SwitchEvent.filter(Column("surface") == surface.rawValue
                                   && Column("result") == SwitchResult.succeeded.rawValue)
                .order(Column("at").desc, Column("id").desc).fetchOne(database)
        }
    }

    /// The newest switches first.
    func recentSwitchEvents(limit: Int = 20) throws -> [SwitchEvent] {
        try read { try SwitchEvent.order(Column("at").desc, Column("id").desc).limit(limit).fetchAll($0) }
    }

    // MARK: Integrations

    /// The install state of an integration, if recorded.
    func integration(_ name: IntegrationName) throws -> Integration? {
        try read { try Integration.fetchOne($0, key: name.rawValue) }
    }

    /// Records the install state of an integration.
    func save(_ integration: Integration) throws {
        try write(integration) { try integration.save($0) }
    }

    // MARK: Settings

    /// The settings; a missing or malformed value is that setting's default.
    func settings() throws -> AppSettings {
        let rows = try read { database in
            try Row.fetchAll(database, sql: "SELECT key, value FROM settings").map { row -> (String, String) in
                (row["key"], row["value"])
            }
        }
        var object: [String: Any] = [:]
        for (key, value) in rows {
            if let parsed = try? JSONSerialization.jsonObject(with: Data(value.utf8), options: [.fragmentsAllowed]) {
                object[key] = parsed
            }
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let data = try JSONSerialization.data(withJSONObject: object)
        return (try? decoder.decode(AppSettings.self, from: data)) ?? AppSettings()
    }

    /// Stores every setting, one row per key.
    func save(_ settings: AppSettings) throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let object = try JSONSerialization.jsonObject(with: encoder.encode(settings)) as? [String: Any] ?? [:]
        var rows: [(String, String)] = []
        for (key, value) in object {
            let data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys])
            rows.append((key, String(bytes: data, encoding: .utf8) ?? "null"))
        }
        try write(rows.map { [$0.0, $0.1] }) { [rows] database in
            for (key, value) in rows {
                try database.execute(sql: "INSERT INTO settings (key, value) VALUES (?, ?) "
                               + "ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                               arguments: [key, value])
            }
        }
    }

    // MARK: Internals

    private func read<T: Sendable>(_ body: @Sendable (Database) throws -> T) throws -> T {
        do {
            return try queue.read(body)
        } catch {
            throw VaultError.storageFailed
        }
    }

    // A JSON column must stay valid JSON: redaction cuts a line at its first secret key, so a payload it breaks
    // is stored as a fixed placeholder object rather than as mangled text.
    private static func redactedJSONText(_ text: String) -> String {
        let redacted = Redaction.redact(text)
        guard redacted != text else { return text }
        let parses = (try? JSONSerialization.jsonObject(with: Data(redacted.utf8), options: [.fragmentsAllowed])) != nil
        return parses ? redacted : #"{"redacted":true}"#
    }

    // Identity and path fields are refused when token-like (SecretGuard); only free-text fields are redacted
    // first, because a redacted id or path would point at the wrong thing.
    private func write<T: Sendable>(_ record: some Sendable, _ body: @Sendable (Database) throws -> T) throws -> T {
        try SecretGuard.check(record)
        do {
            return try queue.write(body)
        } catch let error as DatabaseError where error.resultCode == .SQLITE_CONSTRAINT {
            if (error.message ?? "").contains("account_identity") { throw VaultError.duplicateAccount }
            throw VaultError.invalidRecord
        } catch {
            throw VaultError.storageFailed
        }
    }
}

extension Vault {
    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        // v1 is the schema of contract/schema.sql, statement for statement (VaultSchemaTests holds them equal).
        // A shipped migration never changes: later schema changes are new migrations plus an updated schema.sql.
        migrator.registerMigration("v1") { database in
            try database.execute(sql: schemaV1)
        }
        return migrator
    }

    private static let schemaV1 = """
        CREATE TABLE account (
          id TEXT PRIMARY KEY NOT NULL,
          label TEXT NOT NULL,
          color TEXT,
          email TEXT,
          account_uuid TEXT,
          org_uuid TEXT,
          org_name TEXT,
          plan TEXT,
          owner TEXT NOT NULL CHECK (owner IN ('system', 'switchboard', 'orca')),
          orca_account_id TEXT,
          removed_in_orca INTEGER NOT NULL DEFAULT 0,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          orca_synced_at TEXT
        );

        -- One row per account + organisation (playbook: a duplicate is refused).
        CREATE UNIQUE INDEX account_identity ON account (account_uuid, ifnull(org_uuid, ''))
        WHERE account_uuid IS NOT NULL;

        -- System default is always present and can't be removed (playbook).
        CREATE TRIGGER account_system_undeletable BEFORE DELETE ON account WHEN OLD.id = 'system'
        BEGIN
          SELECT RAISE(ABORT, 'System default cannot be removed');
        END;

        CREATE TABLE code_profile (
          account_id TEXT PRIMARY KEY NOT NULL REFERENCES account (id) ON DELETE CASCADE,
          config_dir TEXT NOT NULL UNIQUE,
          shared_links TEXT NOT NULL DEFAULT '[]',
          share_history INTEGER NOT NULL DEFAULT 1,
          status TEXT NOT NULL CHECK (status IN ('ok', 'missing', 'needs_sign_in')),
          last_verified_at TEXT
        );

        CREATE TABLE desktop_login (
          account_id TEXT PRIMARY KEY NOT NULL REFERENCES account (id) ON DELETE CASCADE,
          snapshot_path TEXT NOT NULL,
          status TEXT NOT NULL CHECK (status IN ('ok', 'needs_relogin', 'needs_update')),
          last_verified_at TEXT
        );

        CREATE TABLE active_state (
          surface TEXT PRIMARY KEY NOT NULL CHECK (surface IN ('code', 'desktop')),
          account_id TEXT NOT NULL REFERENCES account (id),
          since TEXT NOT NULL,
          changed_by TEXT NOT NULL CHECK (changed_by IN ('switchboard', 'orca', 'widget', 'shortcut'))
        );

        CREATE TABLE usage_snapshot (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          account_id TEXT NOT NULL REFERENCES account (id) ON DELETE CASCADE,
          source TEXT NOT NULL CHECK (source IN ('orca', 'statusline', 'endpoint', 'desktop_token')),
          five_hour_pct REAL CHECK (five_hour_pct BETWEEN 0 AND 100),
          seven_day_pct REAL CHECK (seven_day_pct BETWEEN 0 AND 100),
          scoped_weekly TEXT,
          extra_usage TEXT,
          five_hour_resets_at TEXT,
          seven_day_resets_at TEXT,
          fetched_at TEXT NOT NULL,
          status TEXT NOT NULL CHECK (status IN ('ok', 'stale', 'auth_error', 'rate_limited', 'unknown')),
          raw TEXT
        );

        CREATE INDEX usage_snapshot_account_fetched ON usage_snapshot (account_id, fetched_at);

        CREATE TABLE switch_event (
          id TEXT PRIMARY KEY NOT NULL,
          at TEXT NOT NULL,
          surface TEXT NOT NULL CHECK (surface IN ('code', 'desktop')),
          via TEXT NOT NULL CHECK (via IN ('native', 'orca')),
          from_account_id TEXT,
          to_account_id TEXT NOT NULL,
          result TEXT NOT NULL CHECK (result IN ('ok', 'failed', 'restored')),
          restarted INTEGER NOT NULL DEFAULT 0,
          kept_running INTEGER NOT NULL DEFAULT 0,
          error TEXT
        );

        CREATE INDEX switch_event_at ON switch_event (at);

        CREATE TABLE integration (
          name TEXT PRIMARY KEY NOT NULL CHECK (name IN ('shell', 'vscode', 'statusline', 'hooks')),
          installed INTEGER NOT NULL DEFAULT 0,
          files TEXT NOT NULL DEFAULT '[]',
          backup_id TEXT,
          installed_at TEXT
        );

        CREATE TABLE settings (
          key TEXT PRIMARY KEY NOT NULL,
          value TEXT NOT NULL
        );

        INSERT INTO account (id, label, owner, removed_in_orca, created_at, updated_at)
        VALUES ('system', 'System default', 'system', 0, '1970-01-01 00:00:00.000', '1970-01-01 00:00:00.000');
        """
}

/// Refuses values holding token-like strings before they reach SQLite (contract C1.2).
enum SecretGuard {
    static func check(_ value: Any) throws {
        if containsSecret(value) { throw VaultError.secretRejected }
    }

    private static func containsSecret(_ value: Any) -> Bool {
        switch value {
        case let text as String: return Redaction.containsSecret(text)
        case let url as URL: return Redaction.containsSecret(url.absoluteString)
        case is Date, is Bool, is Int, is Int64, is Double: return false
        default:
            return Mirror(reflecting: value).children.contains { containsSecret($0.value) }
        }
    }
}
