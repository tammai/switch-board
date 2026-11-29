import Foundation

/// A step of an atomic write, reported after it completes (a kill right then leaves what the step left).
enum AtomicWriteStep: Sendable, Equatable {
    case tempWritten, tempSynced, renamed, directorySynced
}

/// Why SafeFS refused or failed an edit; the file is left as it was.
public enum SafeFSError: Error, Equatable {
    /// The marked block differs from what Switchboard wrote last (`expected` nil: Switchboard never wrote one).
    case blockEditedByHand(found: String, expected: String?)
    /// Begin/end markers are unbalanced, out of order or repeated.
    case malformedBlock
    /// No marked block to uninstall.
    case blockNotFound
    /// The owned JSON value differs from what Switchboard wrote last.
    case ownedKeyEditedByHand(found: JSONValue?, expected: JSONValue?)
    /// The file isn't a JSON object Switchboard can edit safely (comments, syntax, a non-object on the key path).
    case unparseableJSON
    /// The written file didn't read back as intended; the backup was restored.
    case verifyFailed
    /// A backup folder is missing or its manifest unreadable.
    case backupUnreadable
    /// A system call failed.
    case ioFailure(String)
    /// The edit failed and so did restoring its backup: the file may be neither old nor new; the backup is kept.
    case restoreFailed(backupID: String)
}

/// Safe edits of files the user owns: atomic writes, marked blocks, owned JSON keys, backups (contract C3).
public struct SafeFS: Sendable {
    static let beginMarker = "# >>> switchboard >>>"
    static let endMarker = "# <<< switchboard <<<"

    static let keepBackups = 20

    let root: FileSystemRoot
    let clock: any WallClock
    /// Test seam: runs after an edit's write and before its read-back check.
    var afterWrite: (@Sendable (URL) throws -> Void)?

    /// SafeFS over `root`; backups are named by `clock` and the newest 20 kept.
    public init(root: FileSystemRoot, clock: any WallClock) {
        self.root = root
        self.clock = clock
    }

    // MARK: Atomic write

    static func tempPrefix(for url: URL) -> String { "." + url.lastPathComponent + ".sbtmp-" }

    /// Replaces `url`'s content so a crash leaves either the old or the new bytes (contract C3.1–C3.3).
    public static func atomicWrite(_ data: Data, to url: URL, permissions: Int? = nil) throws {
        try atomicWrite(data, to: url, permissions: permissions, onStep: nil)
    }

    static func atomicWrite(_ data: Data, to url: URL, permissions: Int? = nil,
                            onStep: (@Sendable (AtomicWriteStep) -> Void)?) throws {
        let target = resolvedTarget(url)
        // Still a link after resolving means a loop (or a chain too long to follow): never replace the link.
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: target.path)) == nil else {
            throw SafeFSError.ioFailure("\(url.path) is a symlink loop")
        }
        let folder = target.deletingLastPathComponent()
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw SafeFSError.ioFailure("cannot create \(folder.path)")
        }
        sweepTempFiles(for: target)

        let existingMode = (try? manager.attributesOfItem(atPath: target.path))?[.posixPermissions] as? Int
        let mode = permissions ?? existingMode ?? 0o644
        let temp = folder.appendingPathComponent(tempPrefix(for: target) + UUID().uuidString)

        let descriptor = open(temp.path, O_WRONLY | O_CREAT | O_EXCL, mode_t(mode))
        guard descriptor >= 0 else { throw SafeFSError.ioFailure("cannot create a temp file in \(folder.path)") }
        var renamed = false
        defer { if !renamed { unlink(temp.path) } }
        do {
            defer { close(descriptor) }
            try writeAll(data, to: descriptor)
            // open() applies the umask; set the mode explicitly so a 0600 file stays 0600 and 0644 stays 0644.
            guard fchmod(descriptor, mode_t(mode)) == 0 else { throw SafeFSError.ioFailure("chmod failed") }
            onStep?(.tempWritten)
            // fsync alone doesn't flush the drive cache on macOS; F_FULLFSYNC does (fsync is the fallback).
            guard fcntl(descriptor, F_FULLFSYNC) == 0 || fsync(descriptor) == 0 else {
                throw SafeFSError.ioFailure("fsync failed for \(temp.path)")
            }
            onStep?(.tempSynced)
        }
        guard rename(temp.path, target.path) == 0 else {
            throw SafeFSError.ioFailure("rename failed for \(target.path)")
        }
        renamed = true
        onStep?(.renamed)
        let directoryDescriptor = open(folder.path, O_RDONLY)
        if directoryDescriptor >= 0 {
            fsync(directoryDescriptor)
            close(directoryDescriptor)
        }
        onStep?(.directorySynced)
    }

    // Follows symlinks hop by hop, so a dangling link resolves to the file it names and the link survives the
    // rename; `resolvingSymlinksInPath` leaves a dangling link unresolved.
    static func resolvedTarget(_ url: URL) -> URL {
        var current = url.standardizedFileURL
        for _ in 0..<32 {
            guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: current.path) else {
                break
            }
            current = URL(fileURLWithPath: destination, relativeTo: current.deletingLastPathComponent())
                .standardizedFileURL
        }
        let folder = current.deletingLastPathComponent().resolvingSymlinksInPath()
        return folder.appendingPathComponent(current.lastPathComponent)
    }

    private static func writeAll(_ data: Data, to descriptor: Int32) throws {
        try data.withUnsafeBytes { buffer in
            guard var pointer = buffer.baseAddress else { return }
            var remaining = buffer.count
            while remaining > 0 {
                let written = write(descriptor, pointer, remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw SafeFSError.ioFailure("write failed")
                }
                remaining -= written
                pointer = pointer.advanced(by: written)
            }
        }
    }

    private static func sweepTempFiles(for target: URL) {
        let folder = target.deletingLastPathComponent()
        let prefix = tempPrefix(for: target)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    // MARK: Marked blocks

    /// The body of the marked block in `url`, or nil if there is none.
    public func blockBody(in url: URL) throws -> String? {
        try locateBlock(in: readText(url) ?? "")?.body
    }

    /// Installs or replaces the marked block; `previousBody` is what Switchboard wrote last (nil: never).
    @discardableResult
    public func installBlock(_ body: String, in url: URL, previousBody: String?) throws -> Backup {
        let original = try readText(url)
        let text = original ?? ""
        guard lineRanges(of: Self.beginMarker, in: body).isEmpty, lineRanges(of: Self.endMarker, in: body).isEmpty
        else { throw SafeFSError.malformedBlock }
        let updated: String
        if let block = try locateBlock(in: text) {
            guard block.body == previousBody else {
                throw SafeFSError.blockEditedByHand(found: block.body, expected: previousBody)
            }
            updated = text.replacingCharacters(in: block.bodyRange, with: body)
        } else {
            let endsWithNewline = text.isEmpty || text.unicodeScalars.last == "\n"
            updated = text + (endsWithNewline ? "" : "\n") + Self.beginMarker + "\n" + body + "\n" + Self.endMarker
                + (endsWithNewline ? "\n" : "")
        }
        return try edit(url, to: Data(updated.utf8))
    }

    /// Removes the marked block, restoring the file byte for byte; a file `installBackup` saw absent is removed.
    @discardableResult
    public func uninstallBlock(in url: URL, expectedBody: String, installBackup: Backup?) throws -> Backup {
        let text = try readText(url) ?? ""
        guard let block = try locateBlock(in: text) else { throw SafeFSError.blockNotFound }
        guard block.body == expectedBody else {
            throw SafeFSError.blockEditedByHand(found: block.body, expected: expectedBody)
        }
        var removal = block.fullRange
        let afterEnd = text[block.fullRange.upperBound...]
        if afterEnd.hasPrefix("\n") {
            removal = removal.lowerBound..<text.index(after: block.fullRange.upperBound)
        } else if afterEnd.isEmpty, removal.lowerBound > text.startIndex {
            // No newline after the end marker means install added the newline before the begin marker.
            removal = text.index(before: removal.lowerBound)..<removal.upperBound
        }
        let updated = text.replacingCharacters(in: removal, with: "")
        if updated.isEmpty, let installBackup, try wasAbsent(url, in: installBackup) {
            return try edit(url, to: nil)
        }
        return try edit(url, to: Data(updated.utf8))
    }

    private struct Block {
        let body: String
        let bodyRange: Range<String.Index>
        let fullRange: Range<String.Index>
    }

    private func locateBlock(in text: String) throws -> Block? {
        let begins = lineRanges(of: Self.beginMarker, in: text)
        let ends = lineRanges(of: Self.endMarker, in: text)
        if begins.isEmpty && ends.isEmpty { return nil }
        guard begins.count == 1, ends.count == 1, let begin = begins.first, let end = ends.first,
              begin.upperBound < end.lowerBound else {
            throw SafeFSError.malformedBlock
        }
        let bodyStart = text.index(after: begin.upperBound)
        let bodyEnd = text.index(before: end.lowerBound)
        let bodyRange = bodyStart <= bodyEnd ? bodyStart..<bodyEnd : bodyStart..<bodyStart
        return Block(body: String(text[bodyRange]), bodyRange: bodyRange, fullRange: begin.lowerBound..<end.upperBound)
    }

    // In Swift "\r\n" is one Character, distinct from "\n".
    private static func isLineBreak(_ character: Character) -> Bool { character == "\n" || character == "\r\n" }

    // Ranges of lines that consist exactly of `marker`.
    private func lineRanges(of marker: String, in text: String) -> [Range<String.Index>] {
        var result: [Range<String.Index>] = []
        var searchStart = text.startIndex
        while let found = text.range(of: marker, range: searchStart..<text.endIndex) {
            let atLineStart = found.lowerBound == text.startIndex
                || Self.isLineBreak(text[text.index(before: found.lowerBound)])
            let atLineEnd = found.upperBound == text.endIndex || Self.isLineBreak(text[found.upperBound])
            if atLineStart && atLineEnd { result.append(found) }
            searchStart = found.upperBound
        }
        return result
    }

}

extension SafeFS {
    // MARK: Owned JSON keys

    /// The value at `path` in the JSON file, or nil if the file or key is missing.
    public func ownedValue(_ path: [String], in url: URL) throws -> JSONValue? {
        guard let object = try readJSONObject(url) else { return nil }
        return try value(at: path, in: object)
    }

    /// Sets the owned key at `path`; `previous` is what Switchboard wrote last (nil: never).
    @discardableResult
    public func setOwnedKey(_ path: [String], to newValue: JSONValue, in url: URL, previous: JSONValue?) throws
        -> Backup {
        let object = try readJSONObject(url) ?? [:]
        let current = try value(at: path, in: object)
        guard current == previous else { throw SafeFSError.ownedKeyEditedByHand(found: current, expected: previous) }
        let updated = try setting(path, to: newValue, in: object)
        return try edit(url, to: serialise(updated))
    }

    /// Removes the owned key; the original bytes come back when nothing else changed since `installBackup`.
    @discardableResult
    public func removeOwnedKey(_ path: [String], in url: URL, expected: JSONValue, installBackup: Backup?) throws
        -> Backup {
        let object = try readJSONObject(url) ?? [:]
        let current = try value(at: path, in: object)
        guard current == expected else { throw SafeFSError.ownedKeyEditedByHand(found: current, expected: expected) }
        let updated = try setting(path, to: nil, in: object)

        if let installBackup, let original = try originalFile(url, in: installBackup) {
            if let bytes = original.bytes {
                if let before = try? parseJSONObject(bytes), JSONValue.object(before) == JSONValue.object(updated) {
                    return try edit(url, to: bytes)
                }
            } else if updated.isEmpty {
                return try edit(url, to: nil)
            }
        }
        return try edit(url, to: serialise(updated))
    }

    private func readJSONObject(_ url: URL) throws -> [String: JSONValue]? {
        guard let data = try readData(url) else { return nil }
        return try parseJSONObject(data)
    }

    private func parseJSONObject(_ data: Data) throws -> [String: JSONValue] {
        guard let parsed = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              case .object(let object)? = JSONValue(foundation: parsed) else {
            throw SafeFSError.unparseableJSON
        }
        return object
    }

    private func value(at path: [String], in object: [String: JSONValue]) throws -> JSONValue? {
        guard let first = path.first else { return .object(object) }
        guard let child = object[first] else { return nil }
        if path.count == 1 { return child }
        guard case .object(let nested) = child else { throw SafeFSError.unparseableJSON }
        return try value(at: Array(path.dropFirst()), in: nested)
    }

    // nil removes the key, and any object on the path it leaves empty.
    private func setting(_ path: [String], to newValue: JSONValue?, in object: [String: JSONValue]) throws
        -> [String: JSONValue] {
        guard let first = path.first else { return object }
        var result = object
        if path.count == 1 {
            result[first] = newValue
            return result
        }
        var nested: [String: JSONValue] = [:]
        if let child = object[first] {
            guard case .object(let existing) = child else { throw SafeFSError.unparseableJSON }
            nested = existing
        }
        let updated = try setting(Array(path.dropFirst()), to: newValue, in: nested)
        result[first] = (updated.isEmpty && newValue == nil) ? nil : .object(updated)
        return result
    }

    private func serialise(_ object: [String: JSONValue]) throws -> Data {
        do {
            var data = try JSONSerialization.data(withJSONObject: JSONValue.object(object).foundation,
                                                  options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            data.append(contentsOf: Array("\n".utf8))
            return data
        } catch {
            throw SafeFSError.unparseableJSON
        }
    }

    // MARK: Edit pipeline

    // Capture → backup → write → read back → restore on mismatch (contract C3.4). nil content removes the file.
    private func edit(_ url: URL, to content: Data?) throws -> Backup {
        let backup = try self.backup([url])
        do {
            if let content {
                try Self.atomicWrite(content, to: url)
            } else if FileManager.default.fileExists(atPath: url.path) {
                // Remove what a symlink points at, never the user's link.
                try FileManager.default.removeItem(at: Self.resolvedTarget(url))
            }
            try afterWrite?(url)
            guard try readData(url) == content else { throw SafeFSError.verifyFailed }
        } catch {
            do {
                try restore(backup)
            } catch {
                throw SafeFSError.restoreFailed(backupID: backup.id)
            }
            if let error = error as? SafeFSError { throw error }
            throw SafeFSError.ioFailure("edit of \(url.path) failed")
        }
        return backup
    }

    func readData(_ url: URL) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try Data(contentsOf: url)
        } catch {
            throw SafeFSError.ioFailure("cannot read \(url.path)")
        }
    }

    private func readText(_ url: URL) throws -> String? {
        guard let data = try readData(url) else { return nil }
        guard let text = String(data: data, encoding: .utf8) else {
            throw SafeFSError.ioFailure("\(url.path) isn't UTF-8")
        }
        return text
    }
}
