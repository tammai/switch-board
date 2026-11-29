import Foundation
@testable import SwitchboardShared

let terminalApp = "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"
let itermApp = "/Applications/iTerm.app/Contents/MacOS/iTerm2"
let vscodeApp = "/Applications/Visual Studio Code.app/Contents/Frameworks/"
    + "Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)"
let orcaApp = "/Applications/Orca.app/Contents/MacOS/Orca"
let claudeExecutable = "/Users/example/.local/share/claude/versions/2.1.3"
// A home that is never touched: only its `~/.claude` path is used.
let testRoot = FileSystemRoot(home: URL(fileURLWithPath: "/Users/example"))

// Scripted process scan; never looks at the real machine.
final class FakeScanner: ProcessScanner, @unchecked Sendable {
    struct Failure: Error {}

    let processes: LockedBox<[ScannedProcess]>
    let failing = LockedBox(false)
    let folders: LockedBox<[Int32: String]> = LockedBox([:])
    let folderLookups = LockedBox(0)

    init(_ processes: [ScannedProcess] = []) { self.processes = LockedBox(processes) }

    func scan() async throws -> [ScannedProcess] {
        if failing.value { throw Failure() }
        return processes.value
    }

    func workingDirectory(of pid: Int32) async -> String? {
        folderLookups.mutate { $0 += 1 }
        return folders.value[pid]
    }
}

// launchd → app → shell → claude, with pids derived from the claude pid.
func processTree(_ appExecutable: String, claudePid: Int32, tty: String? = "ttys003") -> [ScannedProcess] {
    [
        ScannedProcess(pid: 1, ppid: 0, tty: nil, executable: "/sbin/launchd"),
        ScannedProcess(pid: claudePid + 2000, ppid: 1, tty: nil, executable: appExecutable),
        ScannedProcess(pid: claudePid + 1000, ppid: claudePid + 2000, tty: tty, executable: "-zsh"),
        ScannedProcess(pid: claudePid, ppid: claudePid + 1000, tty: tty, executable: claudeExecutable)
    ]
}

// The fields F5's hook writes (contract I4.4), with test defaults.
func hookFields(id: String = "s1", pid: Int = 501, state: String = "idle", event: String = "Stop",
                configDir: String? = nil, tty: String? = "ttys003") -> [String: Any] {
    var fields: [String: Any] = [
        "version": 1, "sessionId": id, "event": event, "state": state,
        "updatedAt": 1_764_400_060, "startedAt": 1_764_400_000, "cwd": "/code/app",
        "transcriptPath": "/code/.claude/projects/app/\(id).jsonl", "claudePid": pid
    ]
    if let configDir { fields["configDir"] = configDir }
    if let tty { fields["tty"] = tty }
    return fields
}

// Writes a hook file as `<name>.json` (the session id by default).
@discardableResult
func writeSessionFile(_ home: TempHome, _ fields: [String: Any], name: String? = nil) throws -> URL {
    let data = try JSONSerialization.data(withJSONObject: fields)
    let fileName = (name ?? (fields["sessionId"] as? String ?? "x")) + ".json"
    let file = home.root.switchboardDir.appendingPathComponent("sessions/\(fileName)")
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: file)
    return file
}

// Signals recorded against a scripted process table; nothing real is signalled.
final class FakeSignaller: ProcessSignaller, @unchecked Sendable {
    enum Reaction { case exitOnInterrupt, exitOnTerminate, ignore }

    struct Sent: Equatable {
        let signal: GracefulSignal
        let pid: Int32
        let time: Date
    }

    private let table: LockedBox<[Int32: Reaction]> = LockedBox([:])
    private let log: LockedBox<[Sent]> = LockedBox([])
    private let clock: FakeClock

    init(clock: FakeClock) { self.clock = clock }

    func add(_ pid: Int32, _ reaction: Reaction = .exitOnInterrupt) { table.mutate { $0[pid] = reaction } }

    var sent: [Sent] { log.value }
    var signals: [GracefulSignal] { log.value.map(\.signal) }

    func send(_ signal: GracefulSignal, to pid: Int32) -> Bool {
        log.mutate { $0.append(Sent(signal: signal, pid: pid, time: clock.now())) }
        guard let reaction = table.value[pid] else { return false }
        let exits = switch (signal, reaction) {
        case (.interrupt, .exitOnInterrupt), (.terminate, .exitOnInterrupt), (.terminate, .exitOnTerminate): true
        default: false
        }
        if exits { table.mutate { $0[pid] = nil } }
        return true
    }

    func isAlive(_ pid: Int32) -> Bool { table.value[pid] != nil }
}

// Records what would be focused or typed; an optional async hook runs inside `type`.
final class FakeTerminals: TerminalController, @unchecked Sendable {
    enum Call: Equatable {
        case focus(FocusTarget)
        case type(String, TerminalTab)
        case openWindow(String)
    }

    private let log: LockedBox<[Call]> = LockedBox([])
    let result = LockedBox(ControlResult.done)
    let prepareResult = LockedBox(ControlResult.done)
    let prepared: LockedBox<[RelaunchTarget]> = LockedBox([])
    let onRelaunch: LockedBox<(@Sendable () async -> Void)?> = LockedBox(nil)

    var calls: [Call] { log.value }

    func focus(_ target: FocusTarget) async -> ControlResult {
        log.mutate { $0.append(.focus(target)) }
        return result.value
    }

    func type(_ command: String, into tab: TerminalTab) async -> ControlResult {
        log.mutate { $0.append(.type(command, tab)) }
        await onRelaunch.value?()
        return result.value
    }

    func prepare(_ target: RelaunchTarget) async -> ControlResult {
        prepared.mutate { $0.append(target) }
        return prepareResult.value
    }

    func openWindow(running command: String) async -> ControlResult {
        log.mutate { $0.append(.openWindow(command)) }
        await onRelaunch.value?()
        return result.value
    }
}

// A session row with test defaults: idle, in Terminal.app, on profile A.
func makeSession(_ id: String = "s1", pid: Int32 = 501, state: SessionState = .idle,
                 place: SessionPlace = .terminal, tty: String? = "ttys003",
                 configDir: SessionConfigDir = .path("/profiles/a"), cwd: String? = "/code/app",
                 agentTeam: Bool = false, remote: Bool = false) -> RunningSession {
    let scanOnly = id.hasPrefix("pid-")
    return RunningSession(id: id, sessionId: scanOnly ? nil : id, pid: pid, tty: tty,
                          accountId: scanOnly ? nil : "acc-a", configDir: scanOnly ? .unknown : configDir,
                          cwd: cwd, transcriptPath: nil, state: scanOnly ? .unknown : state, place: place,
                          agentTeam: agentTeam, remote: remote, fromProcessScanOnly: scanOnly,
                          startedAt: nil, lastActivityAt: nil)
}

// The sessions a restarter sees; tests change them as time passes.
final class SessionList: @unchecked Sendable {
    let rows: LockedBox<[RunningSession]>
    let calls = LockedBox(0)
    let beforeEach: LockedBox<(@Sendable (Int) async -> Void)?> = LockedBox(nil)

    init(_ rows: [RunningSession]) { self.rows = LockedBox(rows) }

    var provider: @Sendable () async -> [RunningSession] {
        { [self] in
            calls.mutate { $0 += 1 }
            await beforeEach.value?(calls.value)
            return rows.value
        }
    }

    func update(_ id: String, _ change: @escaping (inout RunningSession) -> Void) {
        rows.mutate { rows in
            for index in rows.indices where rows[index].id == id { change(&rows[index]) }
        }
    }
}

let profileB = SessionTarget(configDir: "/profiles/b")

func restartSwitch(_ target: SessionTarget = profileB, mode: OnSwitch = .restart, maxWait: Double = 120)
    -> SessionSwitch {
    SessionSwitch(id: UUID(), mode: mode, maxWait: maxWait, target: target)
}

// Waits (by yielding, bounded) until `condition` holds.
func eventually(_ condition: @Sendable () async -> Bool) async -> Bool {
    for _ in 0..<100_000 {
        if await condition() { return true }
        await Task.yield()
    }
    return false
}
