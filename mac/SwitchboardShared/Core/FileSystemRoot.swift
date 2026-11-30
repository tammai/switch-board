import Foundation

/// The injected home folder and every Switchboard path derived from it; logic never reads the real home itself.
public struct FileSystemRoot: Sendable, Equatable {
    /// The home folder all paths hang off.
    public let home: URL

    /// A root at `home` (a temp folder in tests).
    public init(home: URL) {
        self.home = home
    }

    /// The signed-in user's real home; only the app's composition root calls this.
    public static func currentUser() -> FileSystemRoot {
        FileSystemRoot(home: FileManager.default.homeDirectoryForCurrentUser)
    }

    /// `~/.claude`, the System default config dir (read only, never modified).
    public var claudeDefaultDir: URL { home.appendingPathComponent(".claude", isDirectory: true) }
    /// `~/.switchboard`, read by the shell integration.
    public var switchboardDir: URL { home.appendingPathComponent(".switchboard", isDirectory: true) }
    /// `~/.switchboard/active-claude-config-dir`.
    public var pointerFile: URL { switchboardDir.appendingPathComponent("active-claude-config-dir") }
    /// `~/Library/Application Support/Switchboard`.
    public var appSupportDir: URL {
        home.appendingPathComponent("Library/Application Support/Switchboard", isDirectory: true)
    }
    /// The SQLite store.
    public var databaseFile: URL { appSupportDir.appendingPathComponent("switchboard.db") }
    /// Backups of every edited user file.
    public var backupsDir: URL { appSupportDir.appendingPathComponent("backups", isDirectory: true) }
    /// Switchboard-owned Claude profiles, `<accountId>/home` each.
    public var profilesDir: URL { appSupportDir.appendingPathComponent("claude-profiles", isDirectory: true) }
    /// Claude Desktop's data folder (contract D1.1, [verify S4]).
    var claudeDesktopDataDir: URL {
        home.appendingPathComponent("Library/Application Support/Claude", isDirectory: true)
    }
    /// Saved Claude Desktop logins, `<accountId>/` each (contract D2.1).
    var desktopSnapshotsDir: URL { appSupportDir.appendingPathComponent("desktop", isDirectory: true) }
    /// Each account's previous Desktop snapshot, `<accountId>/`, outside backup rotation (contract D2.4).
    var desktopPreviousDir: URL { appSupportDir.appendingPathComponent("desktop-previous", isDirectory: true) }
    /// Backups of Claude Desktop's login items, kept apart from config-edit backups (contract D2.3).
    var desktopBackupsDir: URL { appSupportDir.appendingPathComponent("desktop-backups", isDirectory: true) }
    /// The journal of a Desktop operation under way (contract D4.1).
    var desktopJournalFile: URL { appSupportDir.appendingPathComponent("desktop-swap-journal.json") }
}
