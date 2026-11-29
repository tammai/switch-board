import Foundation

/// A backup folder of user files taken before an edit (contract C3.9).
public struct Backup: Sendable, Equatable {
    /// The folder name, `yyyyMMdd-HHmmss-SSS` (plus `-n` when two land in one millisecond).
    public let id: String
    /// The backup folder.
    public let folder: URL
}

struct BackupManifest: Codable {
    struct Entry: Codable {
        let path: String
        let existed: Bool
        let stored: String?
        let mode: Int?
    }

    let files: [Entry]
}

struct BackedUpFile {
    /// The bytes before the edit; nil when the file didn't exist.
    let bytes: Data?
}

extension SafeFS {
    private static let manifestName = "manifest.json"

    /// Copies each file (or records its absence) into a new 0700 backup folder, keeping the newest 20.
    public func backup(_ urls: [URL]) throws -> Backup {
        let manager = FileManager.default
        try makePrivateFolder(root.backupsDir)
        let (id, folder) = try createBackupFolder()

        var entries: [BackupManifest.Entry] = []
        for (index, link) in urls.enumerated() {
            // The file a symlink points at is what an edit changes, so that is what is backed up and restored;
            // a dangling link's target is recorded as absent and the link itself is never touched.
            let url = Self.resolvedTarget(link)
            if let data = try readData(url) {
                let stored = String(index)
                try Self.atomicWrite(data, to: folder.appendingPathComponent(stored), permissions: 0o600)
                // The mode of what a symlink points at, not of the link itself (always 0755).
                let mode = (try? manager.attributesOfItem(atPath: url.path))?[.posixPermissions] as? Int
                entries.append(.init(path: url.path, existed: true, stored: stored, mode: mode))
            } else {
                entries.append(.init(path: url.path, existed: false, stored: nil, mode: nil))
            }
        }
        let manifest = try JSONEncoder().encode(BackupManifest(files: entries))
        try Self.atomicWrite(manifest, to: folder.appendingPathComponent(Self.manifestName), permissions: 0o600)
        try pruneBackups()
        return Backup(id: id, folder: folder)
    }

    /// Puts every file in `backup` back exactly: same bytes and mode, or removed if it didn't exist.
    public func restore(_ backup: Backup) throws {
        for entry in try manifest(of: backup).files {
            let url = URL(fileURLWithPath: entry.path)
            if entry.existed, let stored = entry.stored {
                guard let data = try readData(backup.folder.appendingPathComponent(stored)) else {
                    throw SafeFSError.backupUnreadable
                }
                try Self.atomicWrite(data, to: url, permissions: entry.mode)
            } else if let type = try? FileManager.default.attributesOfItem(atPath: url.path)[.type]
                        as? FileAttributeType {
                // Only a file the edit created is removed. Backups record a symlink's target, so a link found here
                // (a loop) is the user's and stays; a folder there now was never Switchboard's.
                if type == .typeSymbolicLink { continue }
                guard type == .typeRegular else {
                    throw SafeFSError.ioFailure("\(url.path) is not a file; left in place")
                }
                do {
                    try FileManager.default.removeItem(at: url)
                } catch {
                    throw SafeFSError.ioFailure("cannot remove \(url.path)")
                }
            }
        }
    }

    /// Every complete backup (one with a manifest), oldest first.
    public func backups() throws -> [Backup] {
        allBackupFolders().filter {
            FileManager.default.fileExists(atPath: $0.folder.appendingPathComponent(Self.manifestName).path)
        }
    }

    private func allBackupFolders() -> [Backup] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.backupsDir.path)) ?? []
        return names.filter { !$0.hasPrefix(".") }.sorted().map {
            Backup(id: $0, folder: root.backupsDir.appendingPathComponent($0, isDirectory: true))
        }
    }

    func wasAbsent(_ url: URL, in backup: Backup) throws -> Bool {
        try originalFile(url, in: backup).map { $0.bytes == nil } ?? false
    }

    // nil when the original is unknown: the backup rotated out (folder gone) or doesn't list `url`.
    // A backup that exists but can't be read still throws, so a damaged backup is never mistaken for none.
    func originalFile(_ url: URL, in backup: Backup) throws -> BackedUpFile? {
        guard FileManager.default.fileExists(atPath: backup.folder.path) else { return nil }
        let target = Self.resolvedTarget(url).path
        guard let entry = try manifest(of: backup).files.first(where: { $0.path == target }) else { return nil }
        guard entry.existed, let stored = entry.stored else { return BackedUpFile(bytes: nil) }
        guard let data = try readData(backup.folder.appendingPathComponent(stored)) else {
            throw SafeFSError.backupUnreadable
        }
        return BackedUpFile(bytes: data)
    }

    private func manifest(of backup: Backup) throws -> BackupManifest {
        guard let data = try readData(backup.folder.appendingPathComponent(Self.manifestName)),
              let manifest = try? JSONDecoder().decode(BackupManifest.self, from: data),
              manifest.files.allSatisfy(Self.isSafe) else {
            throw SafeFSError.backupUnreadable
        }
        return manifest
    }

    // A manifest is data on disk: its paths must be absolute and its stored names plain file names in the folder.
    private static func isSafe(_ entry: BackupManifest.Entry) -> Bool {
        guard entry.path.hasPrefix("/") else { return false }
        guard let stored = entry.stored else { return !entry.existed }
        return !stored.isEmpty && !stored.contains("/") && stored != "." && stored != ".."
    }

    // mkdir(2) fails on an existing folder, so two backups in one millisecond never share a folder.
    private func createBackupFolder() throws -> (String, URL) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let base = formatter.string(from: clock.now())
        for suffix in 0..<1000 {
            let id = suffix == 0 ? base : "\(base)-\(String(format: "%03d", suffix))"
            let folder = root.backupsDir.appendingPathComponent(id, isDirectory: true)
            if mkdir(folder.path, 0o700) == 0 { return (id, folder) }
            guard errno == EEXIST else { break }
        }
        throw SafeFSError.ioFailure("cannot create a backup folder in \(root.backupsDir.path)")
    }

    // Retention is the newest 20 (docs/schema.md); incomplete folders count, so a crash can't grow the folder.
    private func pruneBackups() throws {
        let all = allBackupFolders()
        for old in all.dropLast(Self.keepBackups) {
            try? FileManager.default.removeItem(at: old.folder)
        }
    }

    private func makePrivateFolder(_ url: URL) throws {
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        } catch {
            throw SafeFSError.ioFailure("cannot create \(url.path)")
        }
    }
}
