import Foundation

/// The running Claude Code sessions, from F5's hook files plus a process scan (contract SR1, SR2), in memory only.
public actor SessionRegistry {
    static let crashGrace: TimeInterval = 60

    // When a session's process was first seen gone, and the file content that was seen then.
    private struct Gone {
        let since: Date
        let updatedAt: Date
        let claudePid: Int32
    }

    private struct Folder {
        let executable: String
        let path: String?
    }

    private let root: FileSystemRoot
    private let scanner: any ProcessScanner
    private let clock: any WallClock
    private let profiles: @Sendable () async -> [CodeProfile]
    private var gone: [String: Gone] = [:]
    private var folders: [Int32: Folder] = [:]

    /// A registry over `root`'s session files; `profiles` maps config dirs to accounts.
    public init(root: FileSystemRoot, scanner: any ProcessScanner, clock: any WallClock,
                profiles: @escaping @Sendable () async -> [CodeProfile]) {
        self.root = root
        self.scanner = scanner
        self.clock = clock
        self.profiles = profiles
    }

    /// Reads the files and the scan once and returns the current list.
    public func refresh() async -> [RunningSession] {
        let files = isFolderNotSymlink(root.switchboardDir) ? SessionHookFile.readAll(in: sessionsFolder) : []
        let scan = try? await scanner.scan()
        let accounts = await profiles()

        // No await from here to the scan-only rows, so a concurrent refresh can't interleave with `gone`.
        let processes = scan.map { Dictionary($0.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first }) }
        let claimants = processes.map { Self.claimants(files, $0) } ?? [:]
        let now = clock.now()
        var rows: [RunningSession] = []
        for file in files {
            var row = hookRow(file, accounts)
            if let processes {
                let claims = claimants[file.claudePid] ?? []
                if let process = processes[file.claudePid], claims.contains(file.sessionId) {
                    gone[file.sessionId] = nil
                    row.tty = file.tty ?? process.tty
                    Self.applyPlace(of: process.pid, in: processes, to: &row)
                    // Several live sessions in one process can't be told apart, so none of them is ever signalled.
                    if claims.count > 1 { row.agentTeam = true }
                } else if markGone(file, now: now) {
                    row.state = .endedUnexpectedly
                } else {
                    continue
                }
            }
            rows.append(row)
        }
        let listed = Set(files.map(\.sessionId))
        gone = gone.filter { listed.contains($0.key) }

        let scanOnly = (scan ?? []).filter { $0.isClaude && claimants[$0.pid] == nil }
        folders = folders.filter { pid, _ in scanOnly.contains { $0.pid == pid } }
        for process in scanOnly {
            var row = RunningSession(id: "pid-\(process.pid)", sessionId: nil, pid: process.pid, tty: process.tty,
                                     accountId: nil, configDir: .unknown, cwd: nil, transcriptPath: nil,
                                     state: .unknown, place: .unknown, agentTeam: false, remote: false,
                                     fromProcessScanOnly: true, startedAt: nil, lastActivityAt: nil)
            if let processes { Self.applyPlace(of: process.pid, in: processes, to: &row) }
            row.cwd = await folder(of: process)
            rows.append(row)
        }
        return rows
    }

    /// Refreshes on every `next()`: at once the first time, then after `seconds` each time (contract SR1.5).
    public nonisolated func updates(every seconds: Double = 1) -> AsyncStream<[RunningSession]> {
        let started = LockedFlag()
        return AsyncStream { [clock] in
            if started.setReturningOld() {
                do { try await clock.sleep(seconds: seconds) } catch { return nil }
            }
            return Task.isCancelled ? nil : await self.refresh()
        }
    }

    private var sessionsFolder: URL { root.switchboardDir.appendingPathComponent("sessions", isDirectory: true) }

    // The files each live Claude process backs: its pid, and its tty when both name one.
    private static func claimants(_ files: [SessionHookFile], _ processes: [Int32: ScannedProcess])
        -> [Int32: Set<String>] {
        var claims: [Int32: Set<String>] = [:]
        for file in files {
            guard let process = processes[file.claudePid], process.isClaude,
                  file.tty == nil || process.tty == nil || file.tty == process.tty else { continue }
            claims[file.claudePid, default: []].insert(file.sessionId)
        }
        return claims
    }

    // True while the session should show as ended unexpectedly; false once its grace is over (its file is removed).
    // A file rewritten since it was first seen gone starts the grace again.
    private func markGone(_ file: SessionHookFile, now: Date) -> Bool {
        let seen = gone[file.sessionId]
        let current = seen.flatMap { $0.updatedAt == file.updatedAt && $0.claudePid == file.claudePid ? $0 : nil }
            ?? Gone(since: now, updatedAt: file.updatedAt, claudePid: file.claudePid)
        gone[file.sessionId] = current
        guard now.timeIntervalSince(current.since) > Self.crashGrace else { return true }
        gone[file.sessionId] = nil
        removeCrashedFile(file)
        return false
    }

    private func folder(of process: ScannedProcess) async -> String? {
        if let cached = folders[process.pid], cached.executable == process.executable { return cached.path }
        let path = await scanner.workingDirectory(of: process.pid)
        folders[process.pid] = Folder(executable: process.executable, path: path)
        return path
    }

    private func hookRow(_ file: SessionHookFile, _ accounts: [CodeProfile]) -> RunningSession {
        let (configDir, accountId) = account(for: file.configDir, accounts)
        return RunningSession(id: file.sessionId, sessionId: file.sessionId, pid: file.claudePid, tty: file.tty,
                              accountId: accountId, configDir: configDir, cwd: file.cwd,
                              transcriptPath: file.transcriptPath, state: file.state, place: .unknown,
                              agentTeam: false, remote: false, fromProcessScanOnly: false, startedAt: file.startedAt,
                              lastActivityAt: file.updatedAt)
    }

    // Absent or `~/.claude` = System default; else the profile with the same real path (contract SR1.3).
    private func account(for path: String?, _ accounts: [CodeProfile]) -> (SessionConfigDir, String?) {
        guard let path else { return (.systemDefault, Account.systemId) }
        let key = configDirKey(path)
        if key == configDirKey(root.claudeDefaultDir.path) { return (.systemDefault, Account.systemId) }
        let match = accounts.first { configDirKey($0.configDir) == key }
        return (.path(path), match?.accountId)
    }

    // Only Switchboard's own cache file, only while it still holds what was seen gone, never through a symlink.
    private func removeCrashedFile(_ seen: SessionHookFile) {
        let file = sessionsFolder.appendingPathComponent(seen.sessionId + ".json")
        guard isFolderNotSymlink(root.switchboardDir), isFolderNotSymlink(sessionsFolder),
              let now = SessionHookFile.read(file, expectedId: seen.sessionId),
              now.updatedAt == seen.updatedAt, now.claudePid == seen.claudePid else { return }
        try? FileManager.default.removeItem(at: file)
    }

    // csh and tcsh expand `!` inside single quotes, so they aren't prompts Switchboard types into.
    private static let shells: Set<String> = ["zsh", "bash", "sh", "fish", "dash", "ksh", "login"]
    private static let remotePrefixes = ["sshd", "mosh-server", "etserver", "etterminal"]
    private static let editors = ["/Visual Studio Code.app/", "/Visual Studio Code - Insiders.app/", "/Cursor.app/",
                                  "/Windsurf.app/", "/VSCodium.app/"]

    // The host is the first ancestor above Claude that isn't a shell; only shells on Claude's own tty may sit
    // between them, and Claude's own parent must be an interactive shell (not `login`), so what holds the tab once
    // Claude exits is a shell prompt (contract SR2.4).
    private static func applyPlace(of pid: Int32, in processes: [Int32: ScannedProcess],
                                   to row: inout RunningSession) {
        guard let claude = processes[pid] else { return }
        var host: ScannedProcess?
        var nested = false
        var visited: Set<Int32> = [pid]
        var parent = claude.ppid
        while let process = processes[parent], visited.insert(parent).inserted {
            let name = baseName(process.executable)
            if process.isClaude { row.agentTeam = true }
            if remotePrefixes.contains(where: name.lowercased().hasPrefix) { row.remote = true }
            if host == nil {
                if shells.contains(name) {
                    if process.tty != claude.tty { nested = true }
                } else {
                    host = process
                }
            }
            parent = process.ppid
        }
        let parentName = processes[claude.ppid].map { baseName($0.executable) }
        let promptParent = parentName.map { shells.contains($0) && $0 != "login" } ?? false
        let found: SessionPlace = nested ? .unknown : place(host: host, claudeTTY: claude.tty)
        row.place = [.terminal, .iterm, .other].contains(found) && !promptParent ? .unknown : found
    }

    // Terminal and iTerm2 need Claude on a tty; any other host is `other` only when it is an app bundle without a tty
    // of its own (a terminal emulator), never a daemon, multiplexer or editor.
    private static func place(host: ScannedProcess?, claudeTTY: String?) -> SessionPlace {
        guard let host else { return .unknown }
        let path = host.executable
        if path.contains("/Terminal.app/") { return claudeTTY == nil ? .unknown : .terminal }
        if path.contains("/iTerm.app/") || path.contains("/Application Support/iTerm2/iTermServer") {
            return claudeTTY == nil ? .unknown : .iterm
        }
        if editors.contains(where: path.contains) { return .vscode }
        if path.contains("/Orca.app/") { return .orca }
        guard path.hasPrefix("/"), path.contains(".app/Contents/"), host.tty == nil, claudeTTY != nil else {
            return .unknown
        }
        return .other
    }

    private static func baseName(_ executable: String) -> String {
        let name = (executable as NSString).lastPathComponent
        return name.hasPrefix("-") ? String(name.dropFirst()) : name
    }
}

// One spelling per config dir: realpath when it resolves, else standardised; NFC.
func configDirKey(_ path: String) -> String {
    (realPath(path) ?? URL(fileURLWithPath: path).standardizedFileURL.path).precomposedStringWithCanonicalMapping
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func setReturningOld() -> Bool {
        lock.withLock {
            defer { value = true }
            return value
        }
    }
}
