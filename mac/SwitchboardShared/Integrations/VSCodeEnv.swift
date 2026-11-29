import Foundation

/// `CLAUDE_CONFIG_DIR` in the Claude Code VS Code extension's environment setting (contract I2) [verify S8].
public struct VSCodeEnvIntegration: OptInIntegration {
    public let name = IntegrationName.vscode
    private static let key = ["claudeCode.environmentVariables"]
    private static let variable = "CLAUDE_CONFIG_DIR"
    private let root: FileSystemRoot
    private let store: IntegrationStore

    /// The integration for the home `root` describes.
    public init(root: FileSystemRoot, clock: any WallClock) {
        self.root = root
        store = IntegrationStore(root: root, clock: clock)
    }

    private var settingsFile: URL {
        root.home.appendingPathComponent("Library/Application Support/Code/User/settings.json")
    }

    public func install() throws {
        if let record = try store.record(name) {
            if record.phase == .installed { return }
            try uninstall()
        }
        let target = Pointer(root: root).read()
        guard target != .invalid else { throw IntegrationError.invalidPointer }
        let current = try store.jsonValue(Self.key, in: settingsFile)
        guard let entries = Self.entries(current),
              !entries.contains(where: { Self.isConfigDirEntry($0) }) else {
            throw IntegrationError.userOwned(path: settingsFile.path)
        }
        try store.pin([settingsFile], for: name)
        var record = IntegrationRecord(phase: .installing, installedAt: store.clock.now(), files: [settingsFile.path],
                                       created: current == nil ? Self.key : [])
        try store.save(record, name)
        try write(target, &record)
        record.phase = .installed
        try store.save(record, name)
    }

    /// Points the extension at `target` after a switch; System default removes Switchboard's entry.
    public func apply(_ target: PointerTarget) throws {
        guard var record = try store.record(name) else { throw IntegrationError.notInstalled }
        guard target != .invalid else { throw IntegrationError.invalidPointer }
        try write(target, &record)
    }

    public func uninstall() throws {
        guard let record = try store.record(name) else { throw IntegrationError.notInstalled }
        let current = try store.jsonValue(Self.key, in: settingsFile)
        let others = try usersEntries(current, record)
        try store.setJSON(Self.key, to: value(others, record), current: current, in: settingsFile)
        try store.restoreOriginalIfUnchanged(settingsFile)
        try store.remove(name)
        try store.release([settingsFile], from: name)
    }

    public func status() -> IntegrationStatus {
        do {
            guard let record = try store.record(name) else { return .notInstalled }
            guard record.phase == .installed else { return .needsAttention("The install was interrupted") }
            let ours = Self.entries(try store.jsonValue(Self.key, in: settingsFile))?.filter(Self.isConfigDirEntry)
            // Either value the record names is Switchboard's; "" is System default, which has no entry.
            let accepted = [record.written ?? "", record.pending].compactMap { $0 }
                .map { $0.isEmpty ? [] : [Self.entry($0)] }
            guard let ours, accepted.contains(ours) else {
                return .needsAttention("\(settingsFile.path) was changed by hand")
            }
            return .installed
        } catch {
            return .needsAttention("\(settingsFile.path) can't be read")
        }
    }

    // The record names the value before the file changes, so a kill in between leaves an entry it recognises.
    private func write(_ target: PointerTarget, _ record: inout IntegrationRecord) throws {
        let current = try store.jsonValue(Self.key, in: settingsFile)
        let others = try usersEntries(current, record)
        var path: String?
        if case .profile(let url) = target { path = url.standardizedFileURL.path }
        record.pending = path ?? ""
        try store.save(record, name)
        let entries = others + (path.map { [Self.entry($0)] } ?? [])
        try store.setJSON(Self.key, to: value(entries, record), current: current, in: settingsFile)
        record.written = path
        record.pending = nil
        try store.save(record, name)
    }

    // The user's own entries; a CLAUDE_CONFIG_DIR entry Switchboard didn't write means a hand edit.
    private func usersEntries(_ current: JSONValue?, _ record: IntegrationRecord) throws -> [JSONValue] {
        guard let entries = Self.entries(current) else { throw IntegrationError.editedByHand(path: settingsFile.path) }
        let ours = [record.written, record.pending].compactMap { $0 }.filter { !$0.isEmpty }.map(Self.entry)
        for entry in entries where Self.isConfigDirEntry(entry) && !ours.contains(entry) {
            throw IntegrationError.editedByHand(path: settingsFile.path)
        }
        return entries.filter { !Self.isConfigDirEntry($0) }
    }

    // An empty list removes the key only when the install created it; the user's own `[]` stays.
    private func value(_ entries: [JSONValue], _ record: IntegrationRecord) -> JSONValue? {
        entries.isEmpty && record.created == Self.key ? nil : .array(entries)
    }

    // nil when the key holds something other than an array of objects.
    private static func entries(_ value: JSONValue?) -> [JSONValue]? {
        guard let value else { return [] }
        guard case .array(let items) = value else { return nil }
        for item in items { guard case .object = item else { return nil } }
        return items
    }

    private static func isConfigDirEntry(_ entry: JSONValue) -> Bool {
        guard case .object(let object) = entry else { return false }
        return object["name"] == .string(variable)
    }

    private static func entry(_ path: String) -> JSONValue {
        .object(["name": .string(variable), "value": .string(path)])
    }
}
