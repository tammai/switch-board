import Foundation

/// What sharing did with one name (contract P2.2).
enum ShareOutcome: Equatable, Sendable {
    case linked, alreadyLinked, userOwned, sourceMissing
    /// A file-system call failed for this name; a removed empty folder is restored unless something took its place.
    case failed
}

/// One shared name and its outcome.
struct ShareResult: Equatable, Sendable {
    let name: String
    let outcome: ShareOutcome
}

/// Creates Switchboard-managed profile homes and links the user's shared setup into them (contract P1, P2).
/// It only ever writes under `claude-profiles/<accountId>/home`, never into `~/.claude` or an Orca home.
struct ProfileSharing: Sendable {
    static let sharedNames = ["skills", "agents", "commands", "plugins", "settings.json", "CLAUDE.md"]
    /// Shared only when the profile shares history [verify S9].
    static let historyName = "projects"

    let root: FileSystemRoot

    /// `claude-profiles/<accountId>/home`, after checking the id (P1.2).
    func homeURL(accountId: String) throws -> URL {
        // The Mac's file system ignores case, so `System` would name the reserved account's folder.
        guard accountId.utf8.count <= 128, accountId.lowercased() != Account.systemId, isPlainName(accountId),
              let first = accountId.utf8.first, !"._-".utf8.contains(first)
        else { throw ProfileError.invalidAccountId }
        return root.profilesDir.appendingPathComponent(accountId, isDirectory: true)
            .appendingPathComponent("home", isDirectory: true)
    }

    /// The home, after checking that `claude-profiles`, `<accountId>` and `home` are real folders, not symlinks,
    /// and that the account folder on disk is spelled exactly `accountId`.
    func existingHome(accountId: String) throws -> URL {
        let home = try homeURL(accountId: accountId)
        guard [root.profilesDir, home.deletingLastPathComponent(), home].allSatisfy(isRealFolder) else {
            throw ProfileError.notAFolder
        }
        try requireOwnFolder(home.deletingLastPathComponent(), accountId: accountId)
        return home
    }

    /// Creates the home (and its account folder) with mode 0700, keeping what is already there.
    func createHome(accountId: String) throws -> URL {
        let home = try homeURL(accountId: accountId)
        do {
            try FileManager.default.createDirectory(at: root.appSupportDir, withIntermediateDirectories: true)
        } catch {
            throw ProfileError.ioFailure
        }
        let accountFolder = home.deletingLastPathComponent()
        try makePrivateFolder(root.profilesDir)
        // Checked before makePrivateFolder's chmod, so a refused case variant leaves the other folder as it is.
        if FileManager.default.fileExists(atPath: accountFolder.path) {
            guard isRealFolder(accountFolder) else { throw ProfileError.notAFolder }
            try requireOwnFolder(accountFolder, accountId: accountId)
        }
        try makePrivateFolder(accountFolder)
        try requireOwnFolder(accountFolder, accountId: accountId)
        try makePrivateFolder(home)
        return home
    }

    /// Links each shared name from `~/.claude` into the profile, in `sharedNames` order (then `projects`).
    func share(accountId: String, shareHistory: Bool) throws -> [ShareResult] {
        let home = try existingHome(accountId: accountId)
        return names(shareHistory: shareHistory).map { name in
            let outcome = (try? link(name, into: home)) ?? .failed
            return ShareResult(name: name, outcome: outcome)
        }
    }

    /// The shared names that are links to `~/.claude` in `home` now.
    func linkedNames(in home: URL, shareHistory: Bool) -> [String] {
        names(shareHistory: shareHistory).filter { name in
            let target = home.appendingPathComponent(name).path
            return (try? FileManager.default.destinationOfSymbolicLink(atPath: target)) == sourcePath(name)
        }
    }

    private func names(shareHistory: Bool) -> [String] {
        Self.sharedNames + (shareHistory ? [Self.historyName] : [])
    }

    private func sourcePath(_ name: String) -> String {
        root.claudeDefaultDir.appendingPathComponent(name).path
    }

    private func link(_ name: String, into home: URL) throws -> ShareOutcome {
        let source = sourcePath(name)
        let target = home.appendingPathComponent(name).path
        var info = stat()
        // stat follows a symlinked source, so a dangling one counts as missing rather than producing a dead link.
        guard stat(source, &info) == 0 else {
            if errno == ENOENT || errno == ENOTDIR { return .sourceMissing }
            throw ProfileError.ioFailure
        }
        let removedFolderMode: mode_t?
        switch try clearTarget(target, linkingTo: source) {
        case .occupied(let outcome): return outcome
        case .free(let mode): removedFolderMode = mode
        }
        guard symlink(source, target) == 0 else {
            // Something appeared at the target; it is the user's unless we had just removed their empty folder.
            if errno == EEXIST {
                guard removedFolderMode == nil else { throw ProfileError.ioFailure }
                return try linkOutcome(target, source: source)
            }
            if let mode = removedFolderMode {
                guard mkdir(target, 0o700) == 0, chmod(target, mode) == 0 else { throw ProfileError.ioFailure }
            }
            throw ProfileError.ioFailure
        }
        return .linked
    }

    private enum TargetState {
        /// Nothing is at the target; `removedFolderMode` is set when an empty folder was removed to get there.
        case free(removedFolderMode: mode_t?)
        case occupied(ShareOutcome)
    }

    private func clearTarget(_ target: String, linkingTo source: String) throws -> TargetState {
        var info = stat()
        guard lstat(target, &info) == 0 else {
            guard errno == ENOENT else { throw ProfileError.ioFailure }
            return .free(removedFolderMode: nil)
        }
        switch info.st_mode & S_IFMT {
        case S_IFLNK:
            return .occupied(try linkOutcome(target, source: source))
        case S_IFDIR:
            // rmdir only removes an empty folder, so a folder that filled up meanwhile stays.
            guard rmdir(target) == 0 else {
                guard errno == ENOTEMPTY || errno == EEXIST else { throw ProfileError.ioFailure }
                return .occupied(.userOwned)
            }
            return .free(removedFolderMode: info.st_mode & 0o7777)
        default:
            return .occupied(.userOwned)
        }
    }

    private func makePrivateFolder(_ url: URL) throws {
        if mkdir(url.path, 0o700) != 0 {
            guard errno == EEXIST else { throw ProfileError.ioFailure }
            guard isRealFolder(url) else { throw ProfileError.notAFolder }
        }
        // Explicit, because the umask can narrow a new folder's mode and an existing one may be wider.
        guard chmod(url.path, 0o700) == 0 else { throw ProfileError.ioFailure }
    }

    private func linkOutcome(_ target: String, source: String) throws -> ShareOutcome {
        var info = stat()
        guard lstat(target, &info) == 0 else { throw ProfileError.ioFailure }
        guard info.st_mode & S_IFMT == S_IFLNK else { return .userOwned }
        guard let existing = try? FileManager.default.destinationOfSymbolicLink(atPath: target) else {
            throw ProfileError.ioFailure
        }
        return existing == source ? .alreadyLinked : .userOwned
    }

    // On a case-insensitive volume `ACCT-1` opens `acct-1`'s folder; realpath returns the name as stored on disk.
    private func requireOwnFolder(_ accountFolder: URL, accountId: String) throws {
        guard let resolved = realPath(accountFolder.path) else { throw ProfileError.ioFailure }
        guard URL(fileURLWithPath: resolved).lastPathComponent == accountId else { throw ProfileError.accountExists }
    }

    private func isRealFolder(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }
}
