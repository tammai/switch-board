import Foundation

/// A Desktop backup: the login items moved out of Claude's folder (contract D2.3).
struct DesktopBackup: Sendable, Equatable {
    let id: String
    let folder: URL
}

/// The journal of a Desktop operation under way (contract D4.1).
struct DesktopJournal: Codable, Sendable, Equatable {
    let backupId: String
    /// The Desktop active account before the operation; nil when there was none.
    let activeAccountId: String?
    /// The account being switched to; nil for *Sign in another account*.
    let targetAccountId: String?
}

/// Claude Desktop's login items and every file operation on them (contract D1, D2, D4.1) [verify S4].
struct DesktopLoginFiles: Sendable {
    struct Item: Sendable {
        let name: String
        let isFolder: Bool
    }

    static let items: [Item] = [
        Item(name: "Cookies", isFolder: false), Item(name: "Cookies-journal", isFolder: false),
        Item(name: "config.json", isFolder: false), Item(name: "Local Storage", isFolder: true),
        Item(name: "Session Storage", isFolder: true), Item(name: "IndexedDB", isFolder: true),
        Item(name: "WebStorage", isFolder: true)
    ]
    static let keepBackups = 10
    static let manifestName = "manifest.json"
    /// Inside a backup: what a put-back took out of Claude's folder, kept rather than deleted (D3.3, D4.2).
    static let displacedName = "displaced"
    /// Inside a backup: the snapshot a save replaced (D3.4).
    static let snapshotName = "snapshot"

    struct Manifest: Codable {
        let existed: [String]
    }

    let root: FileSystemRoot
    let clock: any WallClock

    var dataDir: URL { root.claudeDesktopDataDir }

    /// `accountId`'s snapshot folder; an id that isn't a plain name never becomes a path (D2.1).
    func snapshotFolder(_ accountId: String) throws -> URL {
        guard Self.isPlainName(accountId) else { throw DesktopError.invalidAccount }
        return root.desktopSnapshotsDir.appendingPathComponent(accountId, isDirectory: true)
    }

    /// Whether an id can name a folder: a plain name, never a path (contract D2.1).
    static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".."
            && name.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII
                || "._-".unicodeScalars.contains($0) }
    }

    // MARK: Shape (D1.3)

    /// Refuses as `needsUpdate` unless `folder` and its login items are in the known shape.
    func checkShape(of folder: URL, named what: String) throws {
        try checkNoSymlinkBelowHome(folder, named: what)
        guard kind(of: folder) == .folder else { throw DesktopError.needsUpdate("\(what) wasn't found") }
        for item in Self.items {
            let url = folder.appendingPathComponent(item.name)
            switch kind(of: url) {
            case .absent:
                continue
            case .file where !item.isFolder:
                break
            case .folder where item.isFolder:
                try checkContents(of: url, named: what)
            default:
                let expected = item.isFolder ? "folder" : "file"
                throw DesktopError.needsUpdate("\(item.name) in \(what) isn't a plain \(expected)")
            }
        }
        let config = folder.appendingPathComponent("config.json")
        if kind(of: config) == .file {
            guard let data = try? Data(contentsOf: config),
                  (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
                throw DesktopError.needsUpdate("config.json in \(what) isn't a JSON object")
            }
        }
    }

    /// Whether `folder` holds any login item.
    func hasLogin(in folder: URL) -> Bool {
        Self.items.contains { kind(of: folder.appendingPathComponent($0.name)) != .absent }
    }

    enum Kind { case absent, file, folder, other }

    func kind(of url: URL) -> Kind {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return .absent }
        switch info.st_mode & S_IFMT {
        case S_IFREG: return .file
        case S_IFDIR: return .folder
        default: return .other
        }
    }

    // Every component from the home down is checked, so a symlinked parent can't redirect a write.
    func checkNoSymlinkBelowHome(_ folder: URL, named what: String) throws {
        let home = root.home.standardizedFileURL.pathComponents
        let parts = folder.standardizedFileURL.pathComponents
        guard parts.starts(with: home) else { throw DesktopError.needsUpdate("\(what) is outside the home folder") }
        var url = root.home.standardizedFileURL
        for part in parts.dropFirst(home.count) {
            url.appendPathComponent(part)
            if kind(of: url) == .other { throw DesktopError.needsUpdate("\(url.path) is a symlink") }
        }
    }

    // A folder that can't be listed fails closed: its contents are unknown, not empty.
    private func checkContents(of folder: URL, named what: String) throws {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
            throw DesktopError.needsUpdate("\(folder.lastPathComponent) in \(what) can't be read")
        }
        for name in names {
            let url = folder.appendingPathComponent(name)
            switch kind(of: url) {
            case .file, .absent: continue
            case .folder: try checkContents(of: url, named: what)
            case .other: throw DesktopError.needsUpdate("\(what) holds a symlink or special file")
            }
        }
    }

    // MARK: Copies and comparison

    /// Copies each login item of `source` into `target`, where none may exist yet: to a temp name, then renamed.
    func copyItems(from source: URL, into target: URL, onCopied: (String) throws -> Void) throws {
        sweepTempCopies(in: target)
        for item in Self.items where kind(of: source.appendingPathComponent(item.name)) != .absent {
            let destination = target.appendingPathComponent(item.name)
            let temp = target.appendingPathComponent(Self.tempPrefix(item.name) + UUID().uuidString)
            do {
                try FileManager.default.copyItem(at: source.appendingPathComponent(item.name), to: temp)
            } catch {
                try? FileManager.default.removeItem(at: temp)
                throw DesktopError.ioFailure("\(item.name) couldn't be copied")
            }
            guard rename(temp.path, destination.path) == 0 else {
                try? FileManager.default.removeItem(at: temp)
                throw DesktopError.ioFailure("\(item.name) couldn't be put in place")
            }
            try onCopied(item.name)
        }
    }

    static func tempPrefix(_ name: String) -> String { ".\(name).sbtmp-" }

    /// Removes half-made copies a kill left behind; they may hold another account's login.
    func sweepTempCopies(in folder: URL) {
        for item in Self.items { sweep(prefix: Self.tempPrefix(item.name), in: folder) }
    }

    /// Whether the login items of `first` and `second` are the same, byte for byte.
    func sameItems(_ first: URL, _ second: URL) -> Bool {
        Self.items.allSatisfy {
            sameTree(first.appendingPathComponent($0.name), second.appendingPathComponent($0.name))
        }
    }

    private func sameTree(_ first: URL, _ second: URL) -> Bool {
        switch (kind(of: first), kind(of: second)) {
        case (.absent, .absent):
            return true
        case (.file, .file):
            return FileManager.default.contentsEqual(atPath: first.path, andPath: second.path)
        case (.folder, .folder):
            let manager = FileManager.default
            guard let names = try? manager.contentsOfDirectory(atPath: first.path),
                  let others = try? manager.contentsOfDirectory(atPath: second.path),
                  Set(names) == Set(others) else { return false }
            return names.allSatisfy { sameTree(first.appendingPathComponent($0), second.appendingPathComponent($0)) }
        default:
            return false
        }
    }

    // MARK: Snapshots (D2.2)

    /// Replaces `accountId`'s snapshot whole with the login items of `source`; with `keepingOld`, the snapshot it
    /// replaces goes to a new Desktop backup, made before the swap so a failure leaves the old snapshot in place.
    func replaceSnapshot(_ accountId: String, from source: URL, keepingOld: Bool) throws {
        let destination = try snapshotFolder(accountId)
        try makePrivateFolder(root.desktopSnapshotsDir)
        sweep(prefix: ".\(accountId).sbtmp-", in: root.desktopSnapshotsDir)
        let archive = keepingOld && kind(of: destination) != .absent ? try newArchive() : nil
        let temp = root.desktopSnapshotsDir.appendingPathComponent(".\(accountId).sbtmp-\(UUID().uuidString)")
        let swapped: Bool
        do {
            guard mkdir(temp.path, 0o700) == 0 else {
                throw DesktopError.ioFailure("the snapshot folder couldn't be made")
            }
            try copyItems(from: source, into: temp) { _ in }
            guard sameItems(source, temp) else { throw DesktopError.verifyFailed }
            swapped = kind(of: destination) != .absent
            let result = swapped ? renamex_np(temp.path, destination.path, UInt32(RENAME_SWAP))
                : rename(temp.path, destination.path)
            guard result == 0 else { throw DesktopError.ioFailure("the snapshot couldn't be put in place") }
        } catch {
            try? FileManager.default.removeItem(at: temp)
            if let archive { try? FileManager.default.removeItem(at: archive.folder) }
            throw error
        }
        guard swapped else { return }
        // `temp` now holds the old snapshot.
        guard let archive else {
            try? FileManager.default.removeItem(at: temp)
            return
        }
        guard rename(temp.path, archive.folder.appendingPathComponent(Self.snapshotName).path) == 0 else {
            try? FileManager.default.removeItem(at: archive.folder)
            if renamex_np(temp.path, destination.path, UInt32(RENAME_SWAP)) == 0 {
                // Swapped back: the old snapshot is in place again and `temp` holds only the new copy.
                try? FileManager.default.removeItem(at: temp)
            } else {
                // `temp` still holds the old snapshot: renamed out of the `.sbtmp-` sweep so no later save deletes it.
                let kept = root.desktopSnapshotsDir.appendingPathComponent(".\(accountId).kept-\(UUID().uuidString)")
                _ = rename(temp.path, kept.path)
            }
            throw DesktopError.ioFailure("the replaced snapshot couldn't be kept")
        }
        pruneBackups()
    }
}

extension DesktopLoginFiles {
    // MARK: Backups (D2.3)

    /// A new backup folder whose manifest lists the login items Claude's folder holds now.
    func createBackup() throws -> DesktopBackup {
        let backup = try newBackupFolder()
        let existed = Self.items.map(\.name).filter { kind(of: dataDir.appendingPathComponent($0)) != .absent }
        try write(try encoded(Manifest(existed: existed)), to: backup.folder.appendingPathComponent(Self.manifestName))
        return backup
    }

    /// The backup `id`, when it is a plain name with a readable manifest.
    func backup(id: String) -> DesktopBackup? {
        guard Self.isPlainName(id) else { return nil }
        let folder = root.desktopBackupsDir.appendingPathComponent(id, isDirectory: true)
        let backup = DesktopBackup(id: id, folder: folder)
        return (try? existed(in: backup)) == nil ? nil : backup
    }

    /// Moves every login item the manifest lists out of Claude's folder into the backup.
    func moveIntoBackup(_ backup: DesktopBackup, onMoved: (String) throws -> Void) throws {
        for name in try existed(in: backup) {
            let source = dataDir.appendingPathComponent(name).path
            guard rename(source, backup.folder.appendingPathComponent(name).path) == 0 else {
                throw DesktopError.ioFailure("\(name) couldn't be moved into the backup")
            }
            try onMoved(name)
        }
    }

    /// The login items the backup holds, of those its manifest lists.
    func movedItems(in backup: DesktopBackup) throws -> [String] {
        try existed(in: backup).filter { kind(of: backup.folder.appendingPathComponent($0)) != .absent }
    }

    /// Puts the login back as it was before `backup`: `moved` items come back from it, items the manifest lists
    /// but never moved stay, and any other login item in Claude's folder moves into the backup's `displaced`
    /// folder, never deleted. Nothing changes unless every moved item is still in the backup.
    func putBack(_ backup: DesktopBackup, moved: [String]) throws {
        let existed = Set(try existed(in: backup))
        for name in moved where kind(of: backup.folder.appendingPathComponent(name)) == .absent {
            throw DesktopError.ioFailure("\(name) is missing from the backup")
        }
        for item in Self.items {
            let live = dataDir.appendingPathComponent(item.name)
            let isMoved = moved.contains(item.name)
            if existed.contains(item.name) && !isMoved { continue }
            if kind(of: live) != .absent { try displace(live, into: backup) }
            if isMoved {
                guard rename(backup.folder.appendingPathComponent(item.name).path, live.path) == 0 else {
                    throw DesktopError.ioFailure("\(item.name) couldn't be moved back")
                }
            }
        }
    }

    /// Keeps the newest 10 backups, and always the one an unfinished operation's journal names.
    func pruneBackups() {
        let protected = readJournal()?.backupId
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: root.desktopBackupsDir.path)) ?? [])
            .filter { !$0.hasPrefix(".") }.sorted()
        for name in names.dropLast(Self.keepBackups) where name != protected {
            try? FileManager.default.removeItem(at: root.desktopBackupsDir.appendingPathComponent(name))
        }
    }

    fileprivate func displace(_ live: URL, into backup: DesktopBackup) throws {
        let folder = backup.folder.appendingPathComponent(Self.displacedName, isDirectory: true)
        if kind(of: folder) == .absent, mkdir(folder.path, 0o700) != 0 {
            throw DesktopError.ioFailure("the backup's displaced folder couldn't be made")
        }
        var target = folder.appendingPathComponent(live.lastPathComponent)
        var suffix = 1
        while kind(of: target) != .absent {
            target = folder.appendingPathComponent("\(live.lastPathComponent)-\(suffix)")
            suffix += 1
        }
        guard rename(live.path, target.path) == 0 else {
            throw DesktopError.ioFailure("\(live.lastPathComponent) couldn't be moved into the backup")
        }
    }

    /// A new backup folder for a replaced snapshot; its manifest is written into the folder just made.
    fileprivate func newArchive() throws -> DesktopBackup {
        let backup = try newBackupFolder()
        do {
            try write(try encoded(Manifest(existed: [])), to: backup.folder.appendingPathComponent(Self.manifestName))
        } catch {
            try? FileManager.default.removeItem(at: backup.folder)
            throw error
        }
        return backup
    }

    fileprivate func newBackupFolder() throws -> DesktopBackup {
        try makePrivateFolder(root.desktopBackupsDir)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        let base = formatter.string(from: clock.now())
        for suffix in 0..<1000 {
            let id = suffix == 0 ? base : "\(base)-\(String(format: "%03d", suffix))"
            let folder = root.desktopBackupsDir.appendingPathComponent(id, isDirectory: true)
            if mkdir(folder.path, 0o700) == 0 { return DesktopBackup(id: id, folder: folder) }
            guard errno == EEXIST else { break }
        }
        throw DesktopError.ioFailure("a Desktop backup folder couldn't be made")
    }

    fileprivate func existed(in backup: DesktopBackup) throws -> [String] {
        let known = Set(Self.items.map(\.name))
        guard let data = try? Data(contentsOf: backup.folder.appendingPathComponent(Self.manifestName)),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              manifest.existed.allSatisfy(known.contains) else {
            throw DesktopError.ioFailure("the Desktop backup \(backup.id) can't be read")
        }
        return manifest.existed
    }
}
