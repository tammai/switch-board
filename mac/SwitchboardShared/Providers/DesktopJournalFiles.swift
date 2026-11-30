import Foundation

extension DesktopLoginFiles {
    // MARK: Journal (D4.1)

    /// Anything at the journal's path, a symlink included, means an operation is unfinished.
    var hasJournal: Bool { kind(of: root.desktopJournalFile) != .absent }

    func writeJournal(_ journal: DesktopJournal) throws {
        try checkNoSymlinkBelowHome(root.appSupportDir, named: "Switchboard's folder")
        guard kind(of: root.desktopJournalFile) == .absent else {
            throw DesktopError.ioFailure("something is already at the Desktop journal's path")
        }
        try write(try encoded(journal), to: root.desktopJournalFile)
    }

    /// The journal; nil when it isn't a plain file that parses with plain-name ids.
    func readJournal() -> DesktopJournal? {
        guard kind(of: root.desktopJournalFile) == .file,
              let data = try? Data(contentsOf: root.desktopJournalFile),
              let journal = try? JSONDecoder().decode(DesktopJournal.self, from: data),
              Self.isPlainName(journal.backupId),
              [journal.activeAccountId, journal.targetAccountId].allSatisfy({ $0.map(Self.isPlainName) ?? true })
        else { return nil }
        return journal
    }

    func removeJournal() throws {
        do {
            try FileManager.default.removeItem(at: root.desktopJournalFile)
        } catch {
            throw DesktopError.ioFailure("the Desktop journal couldn't be removed")
        }
    }

    // MARK: Helpers

    func encoded(_ value: some Encodable) throws -> Data {
        do { return try JSONEncoder().encode(value) } catch { throw DesktopError.ioFailure("JSON encoding failed") }
    }

    func write(_ data: Data, to url: URL) throws {
        do {
            try SafeFS.atomicWrite(data, to: url, permissions: 0o600)
        } catch {
            throw DesktopError.ioFailure("\(url.lastPathComponent) couldn't be written")
        }
    }

    func makePrivateFolder(_ url: URL) throws {
        try checkNoSymlinkBelowHome(url, named: url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        } catch {
            throw DesktopError.ioFailure("\(url.lastPathComponent) couldn't be made")
        }
        try checkNoSymlinkBelowHome(url, named: url.lastPathComponent)
    }

    func sweep(prefix: String, in folder: URL) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
