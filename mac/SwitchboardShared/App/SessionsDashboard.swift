import Foundation
import Observation

/// The Sessions tab and the pop-out panel's model: rows, grouping, filter, search, selection, and the row and bulk
/// actions, which run through F7's `SessionActions` and `SessionRestarter` (contract D1–D6).
@MainActor
@Observable
public final class SessionsDashboard {
    public var grouping = SessionGrouping.account
    public var needsYouOnly = false
    public var searchText = ""
    /// Selected row ids; ids no longer listed are dropped on every refresh.
    public var selection: Set<String> = []
    /// The result of the last action, shown until dismissed or replaced.
    public internal(set) var notice: String?
    /// Asked before stopping sessions that may be mid-turn.
    public private(set) var stopQuestion: StopQuestion?
    /// Whether the title column is shown (*Show session titles*).
    public private(set) var showsTitles = true
    /// Sessions in `needs_you`, whatever the filter (contract D2.3).
    public private(set) var needsYouCount = 0

    private let workspace: any SessionsWorkspace
    let timeZone: TimeZone
    private var actions: SessionActions?
    private var restarter: SessionRestarter?
    private(set) var rows: [RunningSession] = []
    private(set) var accounts: [DashboardAccount] = []
    private(set) var labels: [String: String] = [:]
    private var maxWait = Double(AppSettings().restartMaxWaitSec)
    private(set) var busyIds: Set<String> = []

    init(workspace: any SessionsWorkspace, timeZone: TimeZone) {
        self.workspace = workspace
        self.timeZone = timeZone
    }

    /// The rule the menu bar badge and the chip share.
    nonisolated static func needsYouCount(_ rows: [RunningSession]) -> Int {
        rows.filter { $0.state == .needsYou }.count
    }

    func connect(actions: SessionActions, restarter: SessionRestarter) {
        self.actions = actions
        self.restarter = restarter
    }

    /// The registry's rows and the accounts in list order (System default first); `labels` names hidden accounts too.
    func update(sessions: [RunningSession], accounts: [DashboardAccount], labels: [String: String],
                settings: AppSettings) {
        rows = sessions
        self.accounts = accounts
        self.labels = labels
        maxWait = Double(settings.restartMaxWaitSec)
        showsTitles = settings.showSessionTitles
        needsYouCount = Self.needsYouCount(sessions)
        let listed = Set(sessions.map(\.id))
        if !selection.isSubset(of: listed) { selection.formIntersection(listed) }
    }

    // MARK: What is shown

    /// The visible rows, grouped (contract D2).
    public var groups: [SessionGroup] {
        let visible = rows.map(item).filter(isVisible)
        let sorted = visible.sorted { lhs, rhs in
            let order = lhs.project.localizedStandardCompare(rhs.project)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
        switch grouping {
        case .account: return accountGroups(sorted)
        case .project: return projectGroups(sorted)
        case .state: return stateGroups(sorted)
        }
    }

    /// Whether any session runs at all, whatever the filter and search.
    public var hasSessions: Bool { !rows.isEmpty }

    /// The visible rows in display order.
    public var items: [SessionItem] { groups.flatMap(\.items) }

    /// The visible rows that are selected.
    public var selectedItems: [SessionItem] { items.filter { selection.contains($0.id) } }

    /// The accounts every selected row that offers *Move* could go to (⌘M).
    public var selectionMoveTargets: [SessionMoveTarget] {
        moveTargets(for: Set(selectedItems.map(\.id)))
    }

    /// The accounts every one of `ids` that offers *Move* could go to.
    public func moveTargets(for ids: Set<String>) -> [SessionMoveTarget] {
        let movable = rows.filter { ids.contains($0.id) }.map(item).filter { $0.actions.contains(.move) }
        guard let first = movable.first else { return [] }
        return first.moveTargets.filter { target in movable.allSatisfy { $0.moveTargets.contains(target) } }
    }

    public func dismissNotice() {
        notice = nil
    }

    // MARK: Actions (contract D4)

    /// Brings the session's tab, VS Code window or Orca forward.
    public func focus(_ id: String) async {
        notice = nil
        guard let actions, let (row, item) = find(id, offering: .focus) else { return }
        let result = await actions.focus(row)
        if result != .done { notice = Self.focusProblem(result, project: item.project) }
    }

    /// Orca moves its own sessions: bring Orca forward for the user to switch there.
    public func switchInOrca(_ id: String) async {
        notice = nil
        guard let actions, let (row, item) = find(id, offering: .switchInOrca) else { return }
        let result = await actions.focus(row)
        notice = result == .done ? "Switch \(item.project)'s account in Orca."
            : Self.focusProblem(result, project: item.project)
    }

    /// Restarts each chosen row on `accountId` between turns; never writes the pointer or the active account.
    public func move(_ ids: [String], to accountId: String) async {
        notice = nil
        guard let restarter else { return }
        guard !ids.isEmpty else {
            notice = "No session to move."
            return
        }
        guard let account = accounts.first(where: { $0.id == accountId }), let target = account.target else {
            notice = SessionText.accountGone
            return
        }
        var lines: [Int: String] = [:]
        var jobs: [MoveJob] = []
        for (index, id) in ids.enumerated() {
            guard let row = rows.first(where: { $0.id == id }) else {
                lines[index] = SessionText.sessionGone
                continue
            }
            let item = item(row)
            if item.actions.contains(.move), item.moveTargets.contains(where: { $0.id == accountId }) {
                jobs.append(MoveJob(index: index, id: id, project: item.project, account: item.accountLabel))
            } else {
                lines[index] = line(item.project, moveLeftOut(row, item, target: target, label: account.label))
            }
        }
        busyIds.formUnion(jobs.map(\.id))
        let maxWait = maxWait
        let outcomes = await withTaskGroup(of: (Int, RestartOutcome).self) { group in
            for (position, job) in jobs.enumerated() {
                group.addTask { (position, await restarter.move(sessionId: job.id, to: target, maxWait: maxWait)) }
            }
            var outcomes = [RestartOutcome](repeating: .notFound, count: jobs.count)
            for await (position, outcome) in group { outcomes[position] = outcome }
            return outcomes
        }
        busyIds.subtract(jobs.map(\.id))
        var moved = 0
        for (job, outcome) in zip(jobs, outcomes) {
            if let why = SessionText.why(outcome, account: job.account, target: account.label) {
                lines[job.index] = line(job.project, why)
            } else {
                moved += 1
            }
        }
        notice = Self.compose(moved > 0 ? "Moved \(moved) to \(account.label)." : nil, lines)
    }

    /// *Move everything on A to B*: every row on `source` that offers *Move*.
    public func moveAll(from source: String, to accountId: String) async {
        let ids = rows.filter { $0.accountId == source && item($0).actions.contains(.move) }.map(\.id)
        await move(ids, to: accountId)
    }

    /// Stops the chosen rows; asks first when any of them may be mid-turn (contract D4.3).
    public func stop(_ ids: [String]) async {
        notice = nil
        guard actions != nil else { return }
        guard !ids.isEmpty else {
            notice = "No session to stop."
            return
        }
        var eligible: [String] = []
        var lines: [Int: String] = [:]
        for (index, id) in ids.enumerated() {
            guard let row = rows.first(where: { $0.id == id }) else {
                lines[index] = SessionText.sessionGone
                continue
            }
            let item = item(row)
            if item.actions.contains(.stop) {
                eligible.append(id)
            } else {
                lines[index] = line(item.project, stopLeftOut(row, item))
            }
        }
        let leftOut = lines.sorted { $0.key < $1.key }.map(\.value)
        guard !eligible.isEmpty else {
            notice = Self.compose(nil, lines)
            return
        }
        let mayBeMidTurn = eligible.filter { id in rows.first { $0.id == id }?.state != .idle }.count
        if mayBeMidTurn > 0 {
            stopQuestion = question(eligible, mayBeMidTurn: mayBeMidTurn, lines: leftOut)
            return
        }
        await runStop(eligible, confirmed: false, lines: leftOut, stoppedBefore: 0)
    }

    /// The user confirmed the stop question.
    public func confirmStop() async {
        guard let question = stopQuestion else { return }
        await confirm(question)
    }

    /// The user confirmed `question`, even if a dialog cleared it before its button's action ran.
    public func confirm(_ question: StopQuestion) async {
        if stopQuestion == question { stopQuestion = nil }
        await runStop(question.ids, confirmed: true, lines: question.lines, stoppedBefore: question.stoppedBefore)
    }

    /// The user cancelled the stop question: nothing is signalled.
    public func cancelStop() {
        guard let question = stopQuestion else { return }
        stopQuestion = nil
        notice = Self.compose(Self.stoppedText(question.stoppedBefore), question.lines)
    }

    public func copyResumeCommand(_ id: String) {
        notice = nil
        guard let (row, _) = find(id, offering: .copyResumeCommand),
              let command = SessionActions.resumeCommand(for: row) else { return }
        workspace.copy(command)
        notice = "Resume command copied."
    }

    public func openFolder(_ id: String) {
        notice = nil
        guard let (row, item) = find(id, offering: .openFolder), let cwd = row.cwd else { return }
        if !workspace.openFolder(cwd) { notice = "\(item.project)'s folder isn't there any more." }
    }

    public func revealTranscript(_ id: String) {
        notice = nil
        guard let (row, item) = find(id, offering: .revealTranscript), let path = row.transcriptPath else { return }
        if !workspace.revealFile(path) { notice = "\(item.project)'s transcript isn't there any more." }
    }

    /// ↩: focuses the selected row when exactly one is selected.
    public func openSelected() async {
        let selected = selectedItems
        guard selected.count == 1, let only = selected.first else { return }
        await focus(only.id)
    }

    /// ⌫: asks to stop the selected rows.
    public func stopSelected() async {
        await stop(selectedItems.map(\.id))
    }

    /// ⌘M or the bulk bar: moves the selected rows.
    public func moveSelected(to accountId: String) async {
        await move(selectedItems.map(\.id), to: accountId)
    }

    // MARK: Helpers

    private func runStop(_ requested: [String], confirmed: Bool, lines earlier: [String], stoppedBefore: Int) async {
        guard let actions else { return }
        // A move or stop already running on a row owns it until it ends, so a stop confirmed meanwhile skips it.
        let ids = requested.filter { !busyIds.contains($0) }
        let leftOut = earlier + requested.filter(busyIds.contains).map { id in
            line(rows.first { $0.id == id }.map { item($0).project } ?? SessionText.unknownFolder,
                 SessionText.alreadyBusy)
        }
        let listed = ids.compactMap { id in rows.first { $0.id == id }.map { (id, item($0).project) } }
        let projects = Dictionary(listed, uniquingKeysWith: { first, _ in first })
        busyIds.formUnion(ids)
        let outcomes = await withTaskGroup(of: (Int, StopOutcome).self) { group in
            for (position, id) in ids.enumerated() {
                group.addTask { (position, await actions.stop(id: id, confirmed: confirmed)) }
            }
            var outcomes = [StopOutcome](repeating: .notFound, count: ids.count)
            for await (position, outcome) in group { outcomes[position] = outcome }
            return outcomes
        }
        busyIds.subtract(ids)
        var stopped = stoppedBefore
        var askAgain: [String] = []
        var lines = leftOut
        for (id, outcome) in zip(ids, outcomes) {
            switch outcome {
            case .stopped: stopped += 1
            case .needsConfirmation: askAgain.append(id)
            default: lines.append(line(projects[id] ?? SessionText.unknownFolder, SessionText.why(outcome)))
            }
        }
        let head = Self.stoppedText(stopped)
        if askAgain.isEmpty {
            notice = Self.compose(head, lines)
        } else {
            if let head { notice = head }
            stopQuestion = question(askAgain, mayBeMidTurn: askAgain.count, lines: lines, stoppedBefore: stopped)
        }
    }

    private struct MoveJob {
        let index: Int
        let id: String
        let project: String
        let account: String
    }
}
