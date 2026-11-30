import Foundation

/// An outgoing snapshot save under way, recorded in the switch's backup before its first rename (contract D2.4).
/// The names are of folders beside the snapshot (`temp`, `aside`) and beside the previous copy (`older`).
struct OutgoingSave: Codable, Equatable {
    let accountId: String
    /// Whether the account had a snapshot, so whether the save moved it and the previous copy at all.
    let hadSnapshot: Bool
    let temp: String
    let older: String
    let aside: String
}

// Each account's previous Desktop snapshot, outside backup rotation (contract D2.4).
extension DesktopLoginFiles {
    static let outgoingName = "outgoing.json"

    func previousFolder(_ accountId: String) throws -> URL {
        guard Self.isPlainName(accountId) else { throw DesktopError.invalidAccount }
        return root.desktopPreviousDir.appendingPathComponent(accountId, isDirectory: true)
    }

    /// D3.2: saves the login items in `backup` as `accountId`'s snapshot. The snapshot it replaces becomes the previous
    /// copy and the previous copy is parked as `older`; nothing is deleted, so `undoOutgoing` can put all of it back
    /// until `finishOutgoing` runs.
    func saveOutgoing(_ accountId: String, in backup: DesktopBackup, onMovedAside: () throws -> Void) throws {
        let destination = try snapshotFolder(accountId)
        let previous = try previousFolder(accountId)
        let temp = try copyForSnapshot(accountId, from: backup.folder)
        let hadSnapshot = kind(of: destination) != .absent
        let save = OutgoingSave(accountId: accountId, hadSnapshot: hadSnapshot, temp: temp.lastPathComponent,
                                older: ".\(accountId).old-\(UUID().uuidString)",
                                aside: ".\(accountId).sbtmp-\(UUID().uuidString)")
        // On failure the temp copy stays: were the record on disk, a missing temp copy would read as a finished
        // save. Undo or the launch sweep removes it.
        try write(try encoded(save), to: backup.folder.appendingPathComponent(Self.outgoingName))
        if hadSnapshot {
            if kind(of: previous) != .absent {
                try move(previous, to: root.desktopPreviousDir.appendingPathComponent(save.older))
            }
            try move(destination, to: previous)
            try onMovedAside()
        }
        try move(temp, to: destination)
    }

    /// D3.3, D4.2: puts the snapshot and previous copy back as they were before the save `backup` records, which
    /// must be `accountId`'s (the operation's outgoing account). Safe to run again after a kill at any point: each
    /// step checks what is where before it renames.
    func undoOutgoing(in backup: DesktopBackup, of accountId: String?) throws {
        let record = backup.folder.appendingPathComponent(Self.outgoingName)
        guard kind(of: record) != .absent else { return }
        guard let data = try? Data(contentsOf: record),
              let save = try? JSONDecoder().decode(OutgoingSave.self, from: data), isValid(save),
              save.accountId == accountId else {
            throw DesktopError.needsUpdate("the record of an outgoing save couldn't be read")
        }
        try checkNoSymlinkBelowHome(root.desktopSnapshotsDir, named: "the snapshots folder")
        try checkNoSymlinkBelowHome(root.desktopPreviousDir, named: "the previous snapshots folder")
        let destination = try snapshotFolder(save.accountId)
        let previous = try previousFolder(save.accountId)
        let temp = root.desktopSnapshotsDir.appendingPathComponent(save.temp)
        let aside = root.desktopSnapshotsDir.appendingPathComponent(save.aside)
        let older = root.desktopPreviousDir.appendingPathComponent(save.older)
        // The temp copy gone means the new snapshot was put in place: set it aside first.
        if kind(of: temp) == .absent, kind(of: aside) == .absent, kind(of: destination) != .absent {
            try move(destination, to: aside)
        }
        if save.hadSnapshot {
            if kind(of: destination) == .absent, kind(of: previous) != .absent { try move(previous, to: destination) }
            if kind(of: previous) == .absent, kind(of: older) != .absent { try move(older, to: previous) }
        }
        // The record goes before the leftovers, so a rerun never mistakes a finished undo for a finished save.
        do {
            try FileManager.default.removeItem(at: record)
        } catch {
            throw DesktopError.ioFailure("the record of an outgoing save couldn't be removed")
        }
        try? FileManager.default.removeItem(at: temp)
        try? FileManager.default.removeItem(at: aside)
    }

    /// After a switch is done: the older previous copy the save parked is no longer needed.
    func finishOutgoing(in backup: DesktopBackup) {
        guard let data = try? Data(contentsOf: backup.folder.appendingPathComponent(Self.outgoingName)),
              let save = try? JSONDecoder().decode(OutgoingSave.self, from: data), isValid(save) else { return }
        try? FileManager.default.removeItem(at: root.desktopPreviousDir.appendingPathComponent(save.older))
    }

    /// Removes temp copies, set-aside snapshots and parked older copies a kill left after an operation finished;
    /// they hold logins. Runs only while no journal exists, so no undo needs them.
    func sweepOutgoingLeftovers() {
        for (folder, marker) in [(root.desktopSnapshotsDir, ".sbtmp-"), (root.desktopPreviousDir, ".old-")] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names where name.hasPrefix(".") && name.contains(marker) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
        }
    }

    private func isValid(_ save: OutgoingSave) -> Bool {
        let id = save.accountId
        return Self.isPlainName(id) && [save.temp, save.aside].allSatisfy { isTempName($0, ".\(id).sbtmp-") }
            && isTempName(save.older, ".\(id).old-")
    }

    private func isTempName(_ name: String, _ prefix: String) -> Bool {
        Self.isPlainName(name) && name.hasPrefix(prefix) && name.count > prefix.count
    }

    private func move(_ source: URL, to target: URL) throws {
        guard rename(source.path, target.path) == 0 else {
            throw DesktopError.ioFailure("\(source.lastPathComponent) couldn't be moved")
        }
    }

    /// A verified copy of `source`'s login items in a temp folder beside the snapshots.
    private func copyForSnapshot(_ accountId: String, from source: URL) throws -> URL {
        try makePrivateFolder(root.desktopSnapshotsDir)
        try makePrivateFolder(root.desktopPreviousDir)
        sweep(prefix: ".\(accountId).sbtmp-", in: root.desktopSnapshotsDir)
        sweep(prefix: ".\(accountId).old-", in: root.desktopPreviousDir)
        let temp = root.desktopSnapshotsDir.appendingPathComponent(".\(accountId).sbtmp-\(UUID().uuidString)")
        do {
            guard mkdir(temp.path, 0o700) == 0 else {
                throw DesktopError.ioFailure("the snapshot folder couldn't be made")
            }
            try copyItems(from: source, into: temp) { _ in }
            guard sameItems(source, temp) else { throw DesktopError.verifyFailed }
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
        return temp
    }
}
