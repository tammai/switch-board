import Foundation
@testable import SwitchboardShared

/// A Claude Desktop that only records what it was asked; never the real app.
final class FakeDesktopApp: DesktopAppControlling, @unchecked Sendable {
    enum Call: Equatable { case quit, open }

    /// Whether the fake Claude runs.
    let running = LockedBox(false)
    /// Whether a quit request makes it exit.
    let exitsOnQuit = LockedBox(true)
    /// Runs when Claude is asked whether it runs, before it answers (to relaunch it mid-operation).
    let onRunningCheck = LockedBox<(@Sendable () -> Void)?>(nil)
    /// When set, a quit request waits here until the test opens it.
    let quitGate = LockedBox<Gate?>(nil)
    /// The installed version; nil: not installed.
    let installedVersion = LockedBox<String?>(nil)
    private let calls = LockedBox<[Call]>([])

    var recordedCalls: [Call] { calls.value }

    func isRunning() async -> Bool {
        onRunningCheck.value?()
        return running.value
    }

    func requestQuit() async -> Bool {
        calls.mutate { $0.append(.quit) }
        if let gate = quitGate.value { await gate.wait() }
        guard running.value else { return false }
        if exitsOnQuit.value { running.mutate { $0 = false } }
        return true
    }

    func open() async -> Bool {
        // Records only: a test that needs Claude running sets `running` itself.
        calls.mutate { $0.append(.open) }
        return true
    }

    func version() async -> String? { installedVersion.value }
}

/// Holds callers until opened.
actor Gate {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false

    var waiting: Int { waiters.count }

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters = []
    }
}

/// A temp home with a fake Claude Desktop data folder, a file-backed Vault and a `DesktopProvider`.
struct DesktopHarness {
    static let idA = "acc-a"
    static let idB = "acc-b"
    static let loginA: [String: String] = [
        "Cookies": "cookie-a sk-ant-oat01-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
        "Cookies-journal": "journal-a",
        "config.json": #"{"account":"a","oauthToken":"sk-ant-oat01-ConfigSecretAAAAAAAAAAAAAAAA"}"#,
        "Local Storage/leveldb/000003.log": "local-a eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJhIn0.c2lnbmF0dXJlYWFh",
        "IndexedDB/https_claude.ai_0.indexeddb.leveldb/CURRENT": "idb-a"
    ]
    static let loginB: [String: String] = [
        "Cookies": "cookie-b sk-ant-oat01-BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB",
        "config.json": #"{"account":"b"}"#,
        "Local Storage/leveldb/000005.log": "local-b",
        "Session Storage/000001.log": "session-b"
    ]
    /// Files in Claude's folder that are not login items and must never change.
    static let otherFiles: [String: String] = [
        "Preferences": "prefs", "logs/main.log": "log line", "Cache/data_0": "cache"
    ]

    let home: TempHome
    let vault: Vault
    let app = FakeDesktopApp()
    let clock = FakeClock()
    let logs = LogSink()
    let provider: DesktopProvider

    init(home: TempHome? = nil) throws {
        let home = try home ?? TempHome()
        self.home = home
        try FileManager.default.createDirectory(at: home.root.appSupportDir, withIntermediateDirectories: true)
        vault = try Vault(databaseURL: home.root.databaseFile)
        provider = DesktopProvider(root: home.root, vault: vault, app: app, clock: clock, log: logs.log)
    }

    var dataDir: URL { home.root.claudeDesktopDataDir }

    func snapshotDir(_ id: String) -> URL { home.root.desktopSnapshotsDir.appendingPathComponent(id) }

    /// Writes `files` (relative paths) under `folder`.
    static func write(_ files: [String: String], in folder: URL) throws {
        for (path, text) in files {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
    }

    /// Every regular file under `folder` as relative path → text, symlinks and folders left out.
    static func files(in folder: URL) -> [String: String] {
        var result: [String: String] = [:]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else {
            return result
        }
        let base = folder.resolvingSymlinksInPath().path + "/"
        for case let url as URL in walker {
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            let path = url.resolvingSymlinksInPath().path.replacingOccurrences(of: base, with: "")
            result[path] = (try? String(contentsOf: url, encoding: .utf8)) ?? "<binary>"
        }
        return result
    }

    /// Only the login files of `files`.
    static func loginOnly(_ files: [String: String]) -> [String: String] {
        files.filter { key, _ in otherFiles[key] == nil }
    }

    /// Live login files in Claude's folder.
    var liveLogin: [String: String] { Self.loginOnly(Self.files(in: dataDir)) }

    /// Stores an account.
    func addAccount(_ id: String, label: String? = nil) async throws {
        let now = clock.now()
        try await vault.save(Account(id: id, label: label ?? id, color: nil, email: nil, accountUuid: "uuid-\(id)",
                                     orgUuid: nil, orgName: nil, plan: nil, owner: .switchboard, orcaAccountId: nil,
                                     removedInOrca: false, createdAt: now, updatedAt: now, orcaSyncedAt: nil))
    }

    /// Stores a saved Desktop login for `id` with `files` in its snapshot folder.
    func addSnapshot(_ id: String, files: [String: String]) async throws {
        try await addAccount(id)
        let folder = snapshotDir(id)
        try Self.write(files, in: folder)
        try await vault.save(DesktopLogin(accountId: id, snapshotPath: folder.path, status: .ready,
                                          lastVerifiedAt: nil))
    }

    /// The usual start: Claude's folder signed in as A (plus other files), A Desktop-active with a stale snapshot,
    /// B saved.
    func standardSetup() async throws {
        try Self.write(Self.loginA.merging(Self.otherFiles) { first, _ in first }, in: dataDir)
        try await addSnapshot(Self.idA, files: ["Cookies": "stale-a"])
        try await addSnapshot(Self.idB, files: Self.loginB)
        try await vault.save(ActiveState(surface: .desktop, accountId: Self.idA, since: clock.now(),
                                         changedBy: .switchboard))
    }

    func desktopActive() async throws -> String? {
        try await vault.activeState(.desktop)?.accountId
    }

    func desktopEvents() async throws -> [SwitchEvent] {
        try await vault.recentSwitchEvents(limit: 50).filter { $0.surface == .desktop }
    }

    /// Other files in Claude's folder are as `standardSetup` wrote them.
    var otherFilesUntouched: Bool {
        let all = Self.files(in: dataDir)
        return Self.otherFiles.allSatisfy { all[$0.key] == $0.value }
    }
}
