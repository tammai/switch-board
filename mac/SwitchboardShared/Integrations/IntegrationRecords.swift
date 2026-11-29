import CryptoKit
import Foundation

/// What an integration wrote, kept so uninstall can find and remove exactly that (contract I0.6).
struct IntegrationRecord: Codable, Equatable {
    enum Phase: String, Codable {
        case installing, installed
    }

    var version = 1
    var phase: Phase
    var installedAt: Date
    /// User files the integration edits.
    var files: [String]
    /// Marked-block body written per file (shell).
    var blocks: [String: String] = [:]
    /// The value last written, as the integration encodes it; nil when none is in the file.
    var written: String?
    /// A value being written (VS Code), so a kill between record and file still recognises it.
    var pending: String?
    /// The user's value before the install, JSON text (statusLine); nil when there was none.
    var original: String?
    /// JSON keys the install created (`hooks`, `hooks.Stop`, …); only these are removed when left empty.
    var created: [String] = []
}

/// Integration records, pinned originals and Switchboard-owned script files, all under the injected root.
struct IntegrationStore {
    static let allNames: [IntegrationName] = [.shell, .vscode, .statusline, .hooks]

    let root: FileSystemRoot
    var safeFS: SafeFS
    let clock: any WallClock

    init(root: FileSystemRoot, clock: any WallClock) {
        self.root = root
        self.clock = clock
        safeFS = SafeFS(root: root, clock: clock)
    }

    var folder: URL { root.appSupportDir.appendingPathComponent("integrations", isDirectory: true) }
    private var pinsFolder: URL { folder.appendingPathComponent("originals", isDirectory: true) }

    func recordFile(_ name: IntegrationName) -> URL { folder.appendingPathComponent(name.rawValue + ".json") }

    // MARK: Records

    func record(_ name: IntegrationName) throws -> IntegrationRecord? {
        let url = recordFile(name)
        guard let data = try? safeFS.readData(url) else {
            if FileManager.default.fileExists(atPath: url.path) {
                throw IntegrationError.unsupportedFile(path: url.path)
            }
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let record = try? decoder.decode(IntegrationRecord.self, from: data) else {
            throw IntegrationError.unsupportedFile(path: url.path)
        }
        return record
    }

    func save(_ record: IntegrationRecord, _ name: IntegrationName) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let url = recordFile(name)
        try fileEdit(url) {
            try makePrivateFolder(folder)
            try SafeFS.atomicWrite(try encoder.encode(record), to: url, permissions: 0o600)
        }
    }

    func remove(_ name: IntegrationName) throws {
        let url = recordFile(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try fileEdit(url) { try FileManager.default.removeItem(at: url) }
    }

    // MARK: Pinned originals (contract I0.3)

    /// The pinned original of `url`, if one is held.
    func pinned(_ url: URL) -> Backup? {
        let folder = pinsFolder.appendingPathComponent(Self.pinKey(url), isDirectory: true)
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("manifest.json").path) else {
            return nil
        }
        return Backup(id: folder.lastPathComponent, folder: folder)
    }

    /// Pins each file that no other installed integration edits, replacing any stale pin.
    func pin(_ urls: [URL], for name: IntegrationName) throws {
        for url in urls where !isEdited(url, byOtherThan: name) {
            try retirePin(url)
            let target = pinsFolder.appendingPathComponent(Self.pinKey(url), isDirectory: true)
            try fileEdit(url) {
                let backup = try safeFS.backup([url])
                try makePrivateFolder(pinsFolder)
                try FileManager.default.moveItem(at: backup.folder, to: target)
            }
        }
    }

    /// Hands the pins of files no other integration edits back to the rotating backups.
    func release(_ urls: [URL], from name: IntegrationName) throws {
        for url in urls where !isEdited(url, byOtherThan: name) {
            try retirePin(url)
        }
    }

    private func isEdited(_ url: URL, byOtherThan name: IntegrationName) -> Bool {
        let target = SafeFS.resolvedTarget(url).path
        return Self.allNames.filter { $0 != name }.contains { other in
            // An unreadable record still counts as an owner: its pins must survive until it is sorted out.
            guard let record = try? record(other) else {
                return FileManager.default.fileExists(atPath: recordFile(other).path)
            }
            return record.files.contains { SafeFS.resolvedTarget(URL(fileURLWithPath: $0)).path == target }
        }
    }

    // A retired pin becomes an ordinary backup named for now, so the newest-20 rule rotates it out in time.
    private func retirePin(_ url: URL) throws {
        guard let pin = pinned(url) else { return }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        var name = formatter.string(from: clock.now()) + "-pin"
        while FileManager.default.fileExists(atPath: root.backupsDir.appendingPathComponent(name).path) {
            name += "-" + UUID().uuidString.prefix(8)
        }
        try fileEdit(url) {
            try FileManager.default.moveItem(at: pin.folder, to: root.backupsDir.appendingPathComponent(name))
        }
    }

    private static func pinKey(_ url: URL) -> String {
        SHA256.hash(data: Data(SafeFS.resolvedTarget(url).path.utf8)).prefix(8)
            .map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Owned scripts (contract I0.8)

    func writeScript(_ text: String, to url: URL, executable: Bool) throws {
        try refuseSymlinks(to: url)
        try fileEdit(url) {
            try makePrivateFolder(url.deletingLastPathComponent())
            try SafeFS.atomicWrite(Data(text.utf8), to: url, permissions: executable ? 0o755 : 0o644)
        }
    }

    /// Removes a script Switchboard wrote; anything but a regular file (a user's symlink) stays.
    func removeScript(_ url: URL) throws {
        guard (try? refuseSymlinks(to: url)) != nil,
              let type = try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType,
              type == .typeRegular else { return }
        try fileEdit(url) { try FileManager.default.removeItem(at: url) }
    }

    func scriptIsPresent(_ url: URL, _ text: String) -> Bool {
        (try? refuseSymlinks(to: url)) != nil && (try? safeFS.readData(url)) == Data(text.utf8)
    }

    // A symlink on the way to an owned file, from ~/.switchboard down, is the user's: never written through.
    func refuseSymlinks(to url: URL) throws {
        let base = root.switchboardDir.standardizedFileURL.pathComponents
        let parts = url.standardizedFileURL.pathComponents
        guard parts.starts(with: base) else { return }
        var current = root.switchboardDir.standardizedFileURL
        for part in [""] + parts.dropFirst(base.count) {
            if !part.isEmpty { current.appendPathComponent(part) }
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: current.path)) != nil {
                throw IntegrationError.userOwned(path: current.path)
            }
        }
    }

    private func makePrivateFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    // MARK: Errors

    /// Runs a file operation on `url`, reporting failures as `IntegrationError`s naming it.
    @discardableResult
    func fileEdit<T>(_ url: URL, _ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let error as IntegrationError {
            throw error
        } catch let error as SafeFSError {
            switch error {
            case .blockEditedByHand, .ownedKeyEditedByHand, .malformedBlock:
                throw IntegrationError.editedByHand(path: url.path)
            case .unparseableJSON: throw IntegrationError.unsupportedFile(path: url.path)
            default: throw IntegrationError.fileEdit(path: url.path, error)
            }
        } catch {
            throw IntegrationError.fileEdit(path: url.path, .ioFailure("cannot write \(url.path)"))
        }
    }
}

/// `text` single-quoted for `/bin/sh`, so a path or command is passed as one word and never expanded.
func shellQuoted(_ text: String) -> String {
    "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
}
