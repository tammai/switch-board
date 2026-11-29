import Foundation

/// A Code switch as the sessions see it: what *On switch* says, how long to wait, and where to.
public struct SessionSwitch: Sendable, Equatable {
    /// Identifies the switch; an *Ask* answer names it.
    public let id: UUID
    /// The *On switch* setting.
    public let mode: OnSwitch
    /// *Max wait* in seconds.
    public let maxWait: Double
    /// The new account's config dir.
    public let target: SessionTarget

    /// A switch to `target`.
    public init(id: UUID, mode: OnSwitch, maxWait: Double, target: SessionTarget) {
        self.id = id
        self.mode = mode
        self.maxWait = maxWait
        self.target = target
    }
}

/// What a switch did to the running sessions, by session row id.
public struct SessionSwitchReport: Sendable, Equatable {
    /// Each session's outcome; a *Keep* or *Ask* switch leaves out sessions an earlier request is restarting.
    public var outcomes: [String: RestartOutcome]
    /// A VS Code session runs on another account: show "Reload VS Code".
    public var reloadVSCode: Bool
}

/// A switch's result: done, or a question for *Ask each time*.
public enum SwitchSessionsResult: Sendable, Equatable {
    case report(SessionSwitchReport)
    /// Ask *Restart* / *Keep* for these sessions; answer with `answer(switchId:restart:)`.
    case ask(switchId: UUID, sessions: [String], reloadVSCode: Bool)
}

/// Applies *On switch*, *Ask* answers and per-session moves to running sessions (contract SR3, SR4.1).
/// It never writes the pointer or the active account.
public actor SessionRestarter {
    static let poll: TimeInterval = 0.5
    static let maxRestarts = 3

    private struct Job {
        var target: SessionTarget
        // A move is the user's choice for this one session: later switches join it but don't retarget it.
        var isMove: Bool
        var joins = 0
        let token: UUID
        let task: Task<RestartOutcome, Never>
    }

    private struct PendingAsk {
        let id: UUID
        let target: SessionTarget
        let maxWait: Double
        let sessions: [String]
    }

    private struct Classified {
        var outcomes: [String: RestartOutcome] = [:]
        var reloadVSCode = false
        var restartable: [String] = []
    }

    private enum Waited {
        case idle(RunningSession)
        case failed(RestartOutcome)

        var outcome: RestartOutcome {
            if case let .failed(outcome) = self { return outcome }
            return .ended
        }
    }

    private let sessions: @Sendable () async -> [RunningSession]
    private let signaller: any ProcessSignaller
    private let terminals: any TerminalController
    private let clock: any WallClock
    private let root: FileSystemRoot
    private var jobs: [String: Job] = [:]
    private var latestSwitch: UUID?
    private var pendingAsk: PendingAsk?

    /// A restarter reading the current sessions from `sessions` (the registry's `refresh`); `root` names `~/.claude`.
    public init(sessions: @escaping @Sendable () async -> [RunningSession], signaller: any ProcessSignaller,
                terminals: any TerminalController, clock: any WallClock, root: FileSystemRoot) {
        self.sessions = sessions
        self.signaller = signaller
        self.terminals = terminals
        self.clock = clock
        self.root = root
    }

    /// Applies `change.mode` to every running session.
    public func handle(_ change: SessionSwitch) async -> SwitchSessionsResult {
        latestSwitch = change.id
        pendingAsk = nil
        let target = normalized(change.target)
        var classified = Self.classify(await sessions(), target: target, mode: change.mode)
        switch change.mode {
        case .keep, .ask:
            // A restart or move already under way belongs to the request that started it (contract SR3.6).
            let busy = Set(jobs.keys)
            classified.outcomes = classified.outcomes.filter { !busy.contains($0.key) }
            classified.restartable.removeAll { busy.contains($0) }
            if change.mode == .ask {
                if latestSwitch == change.id {
                    pendingAsk = PendingAsk(id: change.id, target: target, maxWait: change.maxWait,
                                            sessions: classified.restartable)
                }
                return .ask(switchId: change.id, sessions: classified.restartable,
                            reloadVSCode: classified.reloadVSCode)
            }
            for id in classified.restartable { classified.outcomes[id] = .kept }
        case .restart:
            let ids = classified.restartable + jobs.keys.filter { !classified.restartable.contains($0) }
            let outcomes = await restart(ids, to: target, maxWait: change.maxWait, isMove: false)
            classified.outcomes.merge(outcomes) { _, new in new }
        }
        return .report(SessionSwitchReport(outcomes: classified.outcomes, reloadVSCode: classified.reloadVSCode))
    }

    /// Answers an *Ask* question; nil when it isn't the latest switch's or was already answered.
    public func answer(switchId: UUID, restart: Bool) async -> SessionSwitchReport? {
        guard let pending = pendingAsk, pending.id == switchId, latestSwitch == switchId else { return nil }
        pendingAsk = nil
        guard restart else {
            return SessionSwitchReport(outcomes: Dictionary(uniqueKeysWithValues: pending.sessions.map { ($0, .kept) }),
                                       reloadVSCode: false)
        }
        let outcomes = await self.restart(pending.sessions, to: pending.target, maxWait: pending.maxWait,
                                          isMove: false)
        return SessionSwitchReport(outcomes: outcomes, reloadVSCode: false)
    }

    /// Restarts one session on `target` between turns, whatever *On switch* says (contract SR4.1).
    public func move(sessionId: String, to target: SessionTarget, maxWait: Double) async -> RestartOutcome {
        let target = normalized(target)
        if jobs[sessionId] != nil { return await startOrJoin(sessionId, target, maxWait, isMove: true).value }
        guard let row = await sessions().first(where: { $0.id == sessionId }) else { return .notFound }
        switch RestartPlanner.plan(row, target: target) {
        case .notRunning: return .ended
        case .alreadyOnTarget: return .alreadyOnTarget
        case let .notTouched(reason): return .notTouched(reason)
        case .restartable: return await startOrJoin(sessionId, target, maxWait, isMove: true).value
        }
    }

    // Test seams: the target of the job under way for `id`, and how many later requests joined it.
    func jobTarget(for id: String) -> SessionTarget? { jobs[id]?.target }
    func jobJoins(for id: String) -> Int { jobs[id]?.joins ?? 0 }

    // `~/.claude` given as a path is System default (contract SR3.1).
    private func normalized(_ target: SessionTarget) -> SessionTarget {
        guard let path = target.configDir, configDirKey(path) == configDirKey(root.claudeDefaultDir.path) else {
            return target
        }
        return .systemDefault
    }

    private static func classify(_ rows: [RunningSession], target: SessionTarget, mode: OnSwitch) -> Classified {
        var classified = Classified()
        for row in rows {
            switch RestartPlanner.plan(row, target: target) {
            case .notRunning: continue
            case .alreadyOnTarget: classified.outcomes[row.id] = .alreadyOnTarget
            case .restartable: classified.restartable.append(row.id)
            case .notTouched(.noHooks): classified.outcomes[row.id] = mode == .keep ? .kept : .notTouched(.noHooks)
            case let .notTouched(reason):
                if reason == .vscode { classified.reloadVSCode = true }
                classified.outcomes[row.id] = .notTouched(reason)
            }
        }
        return classified
    }

    private func restart(_ ids: [String], to target: SessionTarget, maxWait: Double,
                         isMove: Bool) async -> [String: RestartOutcome] {
        // Every job is registered before the first await, so a concurrent switch joins it instead of starting another.
        let tasks = ids.map { ($0, startOrJoin($0, target, maxWait, isMove: isMove)) }
        var outcomes: [String: RestartOutcome] = [:]
        for (id, task) in tasks { outcomes[id] = await task.value }
        return outcomes
    }

    private func startOrJoin(_ id: String, _ target: SessionTarget, _ maxWait: Double,
                             isMove: Bool) -> Task<RestartOutcome, Never> {
        if var job = jobs[id] {
            job.joins += 1
            if isMove || !job.isMove { job.target = target }
            job.isMove = job.isMove || isMove
            jobs[id] = job
            return job.task
        }
        let token = UUID()
        let task = Task { await self.run(id, maxWait: maxWait, token: token) }
        jobs[id] = Job(target: target, isMove: isMove, token: token, task: task)
        return task
    }

    private func run(_ id: String, maxWait: Double, token: UUID) async -> RestartOutcome {
        let outcome = await restartLoop(id, maxWait: maxWait)
        if jobs[id]?.token == token { jobs[id] = nil }
        return outcome
    }

    private func restartLoop(_ id: String, maxWait: Double) async -> RestartOutcome {
        var restarts = 0
        var deadline = clock.now().addingTimeInterval(maxWait)
        while true {
            let waited = await waitUntilIdle(id, until: deadline, relaunched: restarts > 0)
            guard case let .idle(session) = waited else { return waited.outcome }
            switch await nextStep(id, session, restarted: restarts > 0) {
            case let .done(outcome):
                return outcome
            case .waitAgain:
                continue
            case let .restart(step):
                let stopped = await GracefulExit.stop(step.pid, signaller: signaller, clock: clock)
                guard stopped else { return .couldNotStop }
                guard await relaunch(step.place, step.command) == .done else { return .relaunchFailed }
                restarts += 1
                if jobs[id]?.target == step.target { return .restarted }
                if restarts >= Self.maxRestarts { return .tooManySwitches }
                deadline = clock.now().addingTimeInterval(maxWait)
            }
        }
    }

    private struct Ready {
        let pid: Int32
        let command: String
        let place: RelaunchTarget
        let target: SessionTarget
    }

    private enum Step {
        case restart(Ready)
        case waitAgain
        case done(RestartOutcome)
    }

    // Everything that can refuse a restart is checked before the signal, ending with a fresh look at the session:
    // still idle, same process, same target, or it waits again; and still not off limits.
    private func nextStep(_ id: String, _ session: RunningSession, restarted: Bool) async -> Step {
        guard let target = jobs[id]?.target else { return .done(.ended) }
        if let settled = Self.settled(session, target, restarted: restarted) { return .done(settled) }
        guard let sessionId = session.sessionId, let pid = session.pid else { return .done(.ended) }
        guard let command = ResumeCommand.make(sessionId: sessionId, cwd: session.cwd,
                                               configDir: target.configDir) else { return .done(.unsafeCommand) }
        let place = Self.relaunchTarget(session)
        guard await terminals.prepare(place) == .done else { return .done(.cantRelaunch) }
        let fresh = await sessions().first { $0.id == id }
        guard let fresh, fresh.state == .idle, fresh.pid == pid, jobs[id]?.target == target else { return .waitAgain }
        if let settled = Self.settled(fresh, target, restarted: restarted) { return .done(settled) }
        return .restart(Ready(pid: pid, command: command, place: place, target: target))
    }

    // The outcome when the session needs no restart (any more) against `target`; nil when it does.
    private static func settled(_ session: RunningSession, _ target: SessionTarget,
                                restarted: Bool) -> RestartOutcome? {
        switch RestartPlanner.plan(session, target: target) {
        case .notRunning: .ended
        case .alreadyOnTarget: restarted ? .restarted : .alreadyOnTarget
        case let .notTouched(reason): .notTouched(reason)
        case .restartable: nil
        }
    }

    // Busy at the deadline → stillBusy; gone before any relaunch → ended; after a relaunch the resumed session may
    // take a moment to appear, and one that never does is a failed relaunch.
    private func waitUntilIdle(_ id: String, until deadline: Date, relaunched: Bool) async -> Waited {
        var seen = false
        while true {
            let row = await sessions().first { $0.id == id && $0.state != .endedUnexpectedly }
            if let row, row.state == .idle { return .idle(row) }
            seen = seen || row != nil
            if row == nil, !relaunched { return .failed(.ended) }
            if clock.now() >= deadline { return .failed(relaunched && !seen ? .relaunchFailed : .stillBusy) }
            do { try await clock.sleep(seconds: Self.poll) } catch { return .failed(.stillBusy) }
        }
    }

    private static func relaunchTarget(_ session: RunningSession) -> RelaunchTarget {
        switch (session.place, session.tty) {
        case let (.terminal, tty?): .tab(TerminalTab(app: .terminal, tty: tty))
        case let (.iterm, tty?): .tab(TerminalTab(app: .iterm, tty: tty))
        default: .newWindow
        }
    }

    private func relaunch(_ target: RelaunchTarget, _ command: String) async -> ControlResult {
        switch target {
        case let .tab(tab): await terminals.type(command, into: tab)
        case .newWindow: await terminals.openWindow(running: command)
        }
    }
}
