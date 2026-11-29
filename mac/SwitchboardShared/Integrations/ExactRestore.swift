import Foundation

extension IntegrationStore {
    /// The JSON value of `url` (nil when missing); a file that isn't a JSON object is `unsupportedFile`.
    func jsonValue(_ path: [String], in url: URL) throws -> JSONValue? {
        try fileEdit(url) { try safeFS.ownedValue(path, in: url) }
    }

    /// Writes `value` at `path` (nil removes it and any object it leaves empty); `current` guards against a race.
    func setJSON(_ path: [String], to value: JSONValue?, current: JSONValue?, in url: URL) throws {
        guard value != current else { return }
        try fileEdit(url) {
            if let value {
                try safeFS.setOwnedKey(path, to: value, in: url, previous: current)
            } else if let current {
                try safeFS.removeOwnedKey(path, in: url, expected: current, installBackup: nil)
            }
        }
    }

    /// Once Switchboard's values are out of a JSON file, writes the pinned original's bytes back when the JSON is
    /// the same, or removes a file that didn't exist and is now an empty object (contract I0.4).
    func restoreOriginalIfUnchanged(_ url: URL) throws {
        guard let pin = pinned(url), let original = try fileEdit(url, { try safeFS.originalFile(url, in: pin) }) else {
            return
        }
        let current = try fileEdit(url) { try safeFS.readData(url) }
        guard current != original.bytes, let current else { return }
        let same: Bool
        if let bytes = original.bytes {
            same = Self.parse(bytes).map { $0 == Self.parse(current) } ?? false
        } else {
            same = Self.parse(current) == .object([:])
        }
        guard same else { return }
        try fileEdit(url) {
            let before = try safeFS.backup([url])
            do {
                try safeFS.restore(pin)
                guard try safeFS.readData(url) == original.bytes else { throw SafeFSError.verifyFailed }
            } catch {
                do {
                    try safeFS.restore(before)
                } catch {
                    throw SafeFSError.restoreFailed(backupID: before.id)
                }
                throw error
            }
        }
    }

    static func parse(_ data: Data) -> JSONValue? {
        (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
            .flatMap(JSONValue.init(foundation:))
    }

    static func text(_ value: JSONValue) -> String? {
        (try? JSONSerialization.data(withJSONObject: value.foundation, options: [.fragmentsAllowed, .sortedKeys]))
            .flatMap { String(data: $0, encoding: .utf8) }
    }

    static func value(_ text: String?) -> JSONValue? {
        text.flatMap { parse(Data($0.utf8)) }
    }
}
