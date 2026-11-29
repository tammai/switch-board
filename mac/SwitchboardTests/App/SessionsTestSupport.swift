import Foundation
@testable import SwitchboardShared

/// Records pasteboard and Finder requests instead of making them; `pathsExist` decides what Finder would find.
final class FakeWorkspace: SessionsWorkspace, @unchecked Sendable {
    let copied = LockedBox<[String]>([])
    let opened = LockedBox<[String]>([])
    let revealed = LockedBox<[String]>([])
    let pathsExist = LockedBox(true)

    var isUntouched: Bool { copied.value.isEmpty && opened.value.isEmpty && revealed.value.isEmpty }

    func copy(_ text: String) { copied.mutate { $0.append(text) } }

    func openFolder(_ path: String) -> Bool {
        opened.mutate { $0.append(path) }
        return pathsExist.value
    }

    func revealFile(_ path: String) -> Bool {
        revealed.mutate { $0.append(path) }
        return pathsExist.value
    }
}

let utc = TimeZone(identifier: "UTC")!

/// System default, Work (profile a), Personal (profile b) and an account whose profile folder is missing.
let dashboardAccounts = [
    DashboardAccount(id: Account.systemId, label: "System default", tint: .gray, target: .systemDefault),
    DashboardAccount(id: "acc-a", label: "Work", tint: .orange, target: SessionTarget(configDir: "/profiles/a")),
    DashboardAccount(id: "acc-b", label: "Personal", tint: .blue, target: SessionTarget(configDir: "/profiles/b")),
    DashboardAccount(id: "acc-c", label: "Missing", tint: .teal, target: nil)
]

/// A session row as `makeSession` builds it, then changed by `change`.
func session(_ id: String = "s1", pid: Int32 = 501, state: SessionState = .idle, place: SessionPlace = .terminal,
             tty: String? = "ttys003", cwd: String? = "/code/app", agentTeam: Bool = false, remote: Bool = false,
             _ change: (inout RunningSession) -> Void = { _ in }) -> RunningSession {
    var row = makeSession(id, pid: pid, state: state, place: place, tty: tty, cwd: cwd, agentTeam: agentTeam,
                          remote: remote)
    change(&row)
    return row
}

/// Puts a row on profile B (Personal).
func onPersonal(_ row: inout RunningSession) {
    row.accountId = "acc-b"
    row.configDir = .path("/profiles/b")
}

/// Puts a row on System default.
func onSystem(_ row: inout RunningSession) {
    row.accountId = Account.systemId
    row.configDir = .systemDefault
}

/// A dashboard connected to F7's actions and restarter over fakes; nothing real is signalled, typed or focused.
@MainActor
final class DashboardRig {
    let clock = FakeClock()
    let signaller: FakeSignaller
    let terminals = FakeTerminals()
    let workspace = FakeWorkspace()
    let list: SessionList
    let dashboard: SessionsDashboard

    init(_ rows: [RunningSession], accounts: [DashboardAccount] = dashboardAccounts, labels: [String: String] = [:],
         settings: AppSettings = AppSettings(), reaction: FakeSignaller.Reaction = .exitOnInterrupt) {
        signaller = FakeSignaller(clock: clock)
        for row in rows { if let pid = row.pid { signaller.add(pid, reaction) } }
        list = SessionList(rows)
        dashboard = SessionsDashboard(workspace: workspace, timeZone: utc)
        dashboard.connect(
            actions: SessionActions(sessions: list.provider, signaller: signaller, terminals: terminals, clock: clock),
            restarter: SessionRestarter(sessions: list.provider, signaller: signaller, terminals: terminals,
                                        clock: clock, root: testRoot))
        dashboard.update(sessions: rows, accounts: accounts, labels: labels, settings: settings)
    }

    func item(_ id: String) -> SessionItem? {
        dashboard.items.first { $0.id == id }
    }

    var signalledPids: [Int32] { signaller.sent.map(\.pid).sorted() }
}
