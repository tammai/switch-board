import Foundation

/// The `claude` shell function for zsh, bash and fish (contract I1).
public struct ShellHookIntegration: OptInIntegration {
    public let name = IntegrationName.shell
    private let root: FileSystemRoot
    var store: IntegrationStore

    /// The integration for the home `root` describes.
    public init(root: FileSystemRoot, clock: any WallClock) {
        self.root = root
        store = IntegrationStore(root: root, clock: clock)
    }

    private var scripts: [(URL, String)] {
        let folder = root.switchboardDir.appendingPathComponent("shell", isDirectory: true)
        return [(folder.appendingPathComponent("claude.sh"), ShellScripts.posixFunction),
                (folder.appendingPathComponent("claude.fish"), ShellScripts.fishFunction)]
    }

    // zsh is macOS's default shell, so its rc is always edited; other shells only when the user has them.
    private func targets() -> [(url: URL, body: String)] {
        let home = root.home
        var result = [(home.appendingPathComponent(".zshrc"), ShellScripts.posixBlock)]
        for name in [".bashrc", ".bash_profile"] where Self.exists(home.appendingPathComponent(name)) {
            result.append((home.appendingPathComponent(name), ShellScripts.posixBlock))
        }
        var isFolder: ObjCBool = false
        let fish = home.appendingPathComponent(".config/fish", isDirectory: true)
        if FileManager.default.fileExists(atPath: fish.path, isDirectory: &isFolder), isFolder.boolValue {
            result.append((fish.appendingPathComponent("conf.d/switchboard.fish"), ShellScripts.fishBlock))
        }
        return result
    }

    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
            || (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    public func install() throws {
        if let record = try store.record(name) {
            if record.phase == .installed { return }
            try uninstall()
        }
        for (url, _) in scripts { try store.refuseSymlinks(to: url) }
        for (url, text) in scripts { try store.writeScript(text, to: url, executable: false) }
        let targets = targets()
        try store.pin(targets.map(\.url), for: name)
        var record = IntegrationRecord(phase: .installing, installedAt: store.clock.now(),
                                       files: targets.map(\.url.path))
        for target in targets { record.blocks[target.url.path] = target.body }
        try store.save(record, name)
        var done: [URL] = []
        do {
            for target in targets {
                try store.fileEdit(target.url) {
                    try store.safeFS.installBlock(target.body, in: target.url, previousBody: nil)
                }
                done.append(target.url)
            }
        } catch {
            // Undo only what this install wrote: a file that refused holds someone else's block.
            do {
                try removeBlocks(done, record)
                try finish(targets.map(\.url))
            } catch {
                // The undo failed too: the record stays, so uninstall can finish it.
            }
            throw error
        }
        record.phase = .installed
        try store.save(record, name)
    }

    public func uninstall() throws {
        guard let record = try store.record(name) else { throw IntegrationError.notInstalled }
        let files = record.files.map(URL.init(fileURLWithPath:))
        try removeBlocks(files, record)
        try finish(files)
    }

    // Every block is checked before any is removed, so a refusal changes no file. A block already gone (removed by
    // hand, or never written before a kill) is skipped.
    private func removeBlocks(_ files: [URL], _ record: IntegrationRecord) throws {
        for url in files {
            guard let body = record.blocks[url.path],
                  let found = try store.fileEdit(url, { try store.safeFS.blockBody(in: url) }) else { continue }
            if found != body { throw IntegrationError.editedByHand(path: url.path) }
        }
        for url in files {
            guard let body = record.blocks[url.path] else { continue }
            do {
                try store.fileEdit(url) {
                    try store.safeFS.uninstallBlock(in: url, expectedBody: body, installBackup: store.pinned(url))
                }
            } catch IntegrationError.fileEdit(_, .blockNotFound) {
                continue
            }
        }
    }

    private func finish(_ files: [URL]) throws {
        for (url, _) in scripts { try store.removeScript(url) }
        try store.remove(name)
        try store.release(files, from: name)
    }

    public func status() -> IntegrationStatus {
        let record: IntegrationRecord
        do {
            guard let found = try store.record(name) else { return .notInstalled }
            record = found
        } catch {
            return .needsAttention("Switchboard's shell record can't be read")
        }
        guard record.phase == .installed else { return .needsAttention("The install was interrupted") }
        for path in record.files {
            let body = try? store.safeFS.blockBody(in: URL(fileURLWithPath: path))
            if body != record.blocks[path] { return .needsAttention("\(path) was changed by hand") }
        }
        for (url, text) in scripts where !store.scriptIsPresent(url, text) {
            return .needsAttention("\(url.path) is missing")
        }
        return .installed
    }
}
