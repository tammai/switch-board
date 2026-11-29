import CryptoKit
import Foundation

/// Where the statusLine wrapper records `rate_limits` (contract I3.4, U2.1): the one key the wrapper's installer and
/// the usage reader share. The wrapper can only hash the bytes Claude ran with, so nothing but trailing slashes is
/// normalised.
public enum StatusLineFeed {
    /// The feed file for a config dir; nil or empty means System default (`~/.claude`).
    public static func feedFile(configDirPath: String?, root: FileSystemRoot) -> URL {
        var path = configDirPath.flatMap { $0.isEmpty ? nil : $0 } ?? root.claudeDefaultDir.path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        let key = SHA256.hash(data: Data(path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return root.switchboardDir.appendingPathComponent("usage", isDirectory: true)
            .appendingPathComponent(key + ".json")
    }
}

/// Claude's statusLine runs Switchboard's wrapper, which records usage and then the user's own command (I3).
public struct StatusLineFeedIntegration: OptInIntegration {
    public let name = IntegrationName.statusline
    private static let key = ["statusLine"]
    private let root: FileSystemRoot
    private let store: IntegrationStore

    /// The integration for the home `root` describes.
    public init(root: FileSystemRoot, clock: any WallClock) {
        self.root = root
        store = IntegrationStore(root: root, clock: clock)
    }

    private var settingsFile: URL { root.claudeDefaultDir.appendingPathComponent("settings.json") }
    private var wrapper: URL { root.switchboardDir.appendingPathComponent("bin/switchboard-statusline") }

    public func install() throws {
        if let record = try store.record(name) {
            if record.phase == .installed { return }
            try uninstall()
        }
        let current = try store.jsonValue(Self.key, in: settingsFile)
        guard let ours = chained(current) else { throw IntegrationError.userOwned(path: settingsFile.path) }
        try store.writeScript(HookScripts.statusLineWrapper, to: wrapper, executable: true)
        try store.pin([settingsFile], for: name)
        var record = IntegrationRecord(phase: .installing, installedAt: store.clock.now(), files: [settingsFile.path],
                                       written: IntegrationStore.text(ours),
                                       original: current.flatMap(IntegrationStore.text))
        try store.save(record, name)
        try store.setJSON(Self.key, to: ours, current: current, in: settingsFile)
        record.phase = .installed
        try store.save(record, name)
    }

    public func uninstall() throws {
        guard let record = try store.record(name) else { throw IntegrationError.notInstalled }
        let current = try store.jsonValue(Self.key, in: settingsFile)
        let original = IntegrationStore.value(record.original)
        if current == IntegrationStore.value(record.written) {
            try store.setJSON(Self.key, to: original, current: current, in: settingsFile)
        } else if current != original {
            throw IntegrationError.editedByHand(path: settingsFile.path)
        }
        try store.restoreOriginalIfUnchanged(settingsFile)
        try store.removeScript(wrapper)
        try store.remove(name)
        try store.release([settingsFile], from: name)
    }

    public func status() -> IntegrationStatus {
        do {
            guard let record = try store.record(name) else { return .notInstalled }
            guard record.phase == .installed else { return .needsAttention("The install was interrupted") }
            guard try store.jsonValue(Self.key, in: settingsFile) == IntegrationStore.value(record.written) else {
                return .needsAttention("\(settingsFile.path) was changed by hand")
            }
            guard store.scriptIsPresent(wrapper, HookScripts.statusLineWrapper) else {
                return .needsAttention("\(wrapper.path) is missing")
            }
            return .installed
        } catch {
            return .needsAttention("\(settingsFile.path) can't be read")
        }
    }

    // nil when the user's statusLine isn't a command Switchboard can chain (or already names the wrapper).
    private func chained(_ current: JSONValue?) -> JSONValue? {
        let command = shellQuoted(wrapper.path)
        guard let current else { return .object(["type": .string("command"), "command": .string(command)]) }
        guard case .object(var object) = current, case .string(let users)? = object["command"],
              object["type"] == .string("command"),
              !users.contains(wrapper.path) else { return nil }
        object["command"] = .string(command + " " + shellQuoted(users))
        return .object(object)
    }
}
