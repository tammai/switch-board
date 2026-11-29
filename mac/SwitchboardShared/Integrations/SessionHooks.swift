import Foundation

/// Claude Code hooks that record each session's state in `~/.switchboard/sessions/` (contract I4) [verify S9].
public struct SessionHooksIntegration: OptInIntegration {
    public let name = IntegrationName.hooks
    static let events = ["SessionStart", "UserPromptSubmit", "Stop", "SessionEnd", "Notification"]
    private static let key = ["hooks"]
    private let root: FileSystemRoot
    private let store: IntegrationStore

    /// The integration for the home `root` describes.
    public init(root: FileSystemRoot, clock: any WallClock) {
        self.root = root
        store = IntegrationStore(root: root, clock: clock)
    }

    private var settingsFile: URL { root.claudeDefaultDir.appendingPathComponent("settings.json") }
    private var script: URL { root.switchboardDir.appendingPathComponent("bin/switchboard-session-hook") }

    private var group: JSONValue {
        let hook = JSONValue.object(["type": .string("command"), "command": .string(shellQuoted(script.path))])
        return .object(["hooks": .array([hook])])
    }

    public func install() throws {
        if let record = try store.record(name) {
            if record.phase == .installed { return }
            try uninstall()
        }
        let current = try store.jsonValue(Self.key, in: settingsFile)
        guard let (hooks, created) = try withGroup(current) else {
            throw IntegrationError.userOwned(path: settingsFile.path)
        }
        try store.writeScript(HookScripts.sessionHook, to: script, executable: true)
        try store.pin([settingsFile], for: name)
        var record = IntegrationRecord(phase: .installing, installedAt: store.clock.now(), files: [settingsFile.path],
                                       written: IntegrationStore.text(group), created: created)
        try store.save(record, name)
        try store.setJSON(Self.key, to: hooks, current: current, in: settingsFile)
        record.phase = .installed
        try store.save(record, name)
    }

    public func uninstall() throws {
        guard let record = try store.record(name) else { throw IntegrationError.notInstalled }
        let current = try store.jsonValue(Self.key, in: settingsFile)
        if let current {
            guard case .object(let hooks) = current, let ours = IntegrationStore.value(record.written) else {
                throw IntegrationError.editedByHand(path: settingsFile.path)
            }
            let remaining = try without(ours, in: hooks, created: record.created)
            let dropHooks = remaining.isEmpty && record.created.contains("hooks")
            try store.setJSON(Self.key, to: dropHooks ? nil : .object(remaining), current: current, in: settingsFile)
        }
        try store.restoreOriginalIfUnchanged(settingsFile)
        try store.removeScript(script)
        try store.remove(name)
        try store.release([settingsFile], from: name)
    }

    public func status() -> IntegrationStatus {
        do {
            guard let record = try store.record(name) else { return .notInstalled }
            guard record.phase == .installed else { return .needsAttention("The install was interrupted") }
            guard case .object(let hooks)? = try store.jsonValue(Self.key, in: settingsFile),
                  let ours = IntegrationStore.value(record.written),
                  Self.events.allSatisfy({ Self.groups(hooks[$0])?.contains(ours) == true }),
                  (try? without(ours, in: hooks, created: [])) != nil else {
                return .needsAttention("\(settingsFile.path) was changed by hand")
            }
            guard store.scriptIsPresent(script, HookScripts.sessionHook) else {
                return .needsAttention("\(script.path) is missing")
            }
            return .installed
        } catch {
            return .needsAttention("\(settingsFile.path) can't be read")
        }
    }

    // The hooks with Switchboard's group after the user's own for each event, and the keys that adds; nil for a
    // shape that isn't Claude's.
    private func withGroup(_ current: JSONValue?) throws -> (JSONValue, [String])? {
        var hooks: [String: JSONValue] = [:]
        var created: [String] = []
        if let current {
            guard case .object(let object) = current else { return nil }
            hooks = object
        } else {
            created.append("hooks")
        }
        for event in Self.events {
            guard let groups = Self.groups(hooks[event]) else { return nil }
            if hooks[event] == nil { created.append("hooks." + event) }
            // Switchboard's script already named here means a record was lost: never add a second copy.
            if groups.contains(where: mentionsScript) { throw IntegrationError.editedByHand(path: settingsFile.path) }
            hooks[event] = .array(groups + [group])
        }
        return (.object(hooks), created)
    }

    // Removes Switchboard's groups, then the events the install created that are left empty; any other group naming
    // the script is a hand edit.
    private func without(_ ours: JSONValue, in hooks: [String: JSONValue], created: [String]) throws
        -> [String: JSONValue] {
        var result = hooks
        for (event, value) in hooks {
            guard let groups = Self.groups(value), groups.contains(where: mentionsScript) else { continue }
            let kept = groups.filter { $0 != ours }
            if kept.contains(where: mentionsScript) { throw IntegrationError.editedByHand(path: settingsFile.path) }
            result[event] = kept.isEmpty && created.contains("hooks." + event) ? nil : .array(kept)
        }
        return result
    }

    private static func groups(_ value: JSONValue?) -> [JSONValue]? {
        guard let value else { return [] }
        guard case .array(let groups) = value else { return nil }
        return groups
    }

    private func mentionsScript(_ value: JSONValue) -> Bool {
        switch value {
        case .string(let text): text.contains(script.path)
        case .array(let items): items.contains(where: mentionsScript)
        case .object(let object): object.values.contains(where: mentionsScript)
        default: false
        }
    }
}
