import Foundation

// Building the rows and groups (contract D1–D3).
extension SessionsDashboard {
    /// The chip's text: whether the filter is on, and the count (contract D2.3).
    public var needsYouChipText: String {
        (needsYouOnly ? "Only needs you · " : "Needs you · ") + "\(needsYouCount)"
    }

    /// Accounts with at least one row that can be moved, for *Move everything on…*.
    public var moveAllSources: [SessionMoveTarget] {
        accounts.filter { account in
            rows.contains { $0.accountId == account.id && item($0).actions.contains(.move) }
        }
        .map { SessionMoveTarget(id: $0.id, label: $0.label, tint: $0.tint) }
    }

    /// Where *Move everything on* `accountId` can send its rows.
    public func moveAllTargets(from accountId: String) -> [SessionMoveTarget] {
        accounts.compactMap { account in
            guard account.id != accountId, account.target != nil else { return nil }
            return SessionMoveTarget(id: account.id, label: account.label, tint: account.tint)
        }
    }

    func item(_ row: RunningSession) -> SessionItem {
        let state = SessionText.state(row.state)
        let account = row.accountId.flatMap { id in accounts.first { $0.id == id } }
        let accountLabel = account?.label ?? row.accountId.flatMap { labels[$0] } ?? SessionText.unknownAccount
        let project = SessionText.project(row.cwd)
        let place = SessionText.place(row)
        let isBusy = busyIds.contains(row.id)
        let targets = moveTargets(row)
        var offered = offeredActions(row, hasTargets: !targets.isEmpty)
        if isBusy { offered.formIntersection([.copyResumeCommand, .openFolder, .revealTranscript]) }
        return SessionItem(
            id: row.id, project: project, accountLabel: accountLabel, tint: account?.tint, state: row.state,
            stateText: state.text, stateSymbol: state.symbol, placeText: place,
            started: row.startedAt.map { TimeText.clock($0, timeZone: timeZone) },
            lastActivity: row.lastActivityAt.map { TimeText.clock($0, timeZone: timeZone) }, title: nil,
            detailHint: row.fromProcessScanOnly ? SessionText.limitedHint : SessionText.unavailableHint,
            isLimited: row.fromProcessScanOnly,
            accessibilityLabel: "\(project), \(state.text), \(accountLabel), \(place)", actions: offered,
            moveTargets: offered.contains(.move) ? targets : [], isBusy: isBusy, accountId: row.accountId,
            cwd: row.cwd)
    }

    func moveTargets(_ row: RunningSession) -> [SessionMoveTarget] {
        accounts.compactMap { account in
            guard let target = account.target, account.id != row.accountId,
                  !RestartPlanner.isOn(row, target) else { return nil }
            return SessionMoveTarget(id: account.id, label: account.label, tint: account.tint)
        }
    }

    func offeredActions(_ row: RunningSession, hasTargets: Bool) -> Set<SessionRowAction> {
        if row.inOrca, row.state != .endedUnexpectedly { return [.focus, .switchInOrca] }
        // An ended row stays a minute so it can be resumed by hand (playbook); it can't be focused, moved or stopped.
        var offered = row.state == .endedUnexpectedly ? [] : liveActions(row, hasTargets: hasTargets)
        // A config dir that matches no account came from the hook file alone: never put it in a command.
        if row.accountId != nil, SessionActions.resumeCommand(for: row) != nil { offered.insert(.copyResumeCommand) }
        if row.cwd != nil { offered.insert(.openFolder) }
        if row.transcriptPath != nil { offered.insert(.revealTranscript) }
        return offered
    }

    private func liveActions(_ row: RunningSession, hasTargets: Bool) -> Set<SessionRowAction> {
        var offered: Set<SessionRowAction> = []
        let canFocus = switch row.place {
        case .terminal, .iterm: row.tty != nil
        case .vscode: row.cwd != nil
        case .orca, .other, .unknown: false
        }
        if canFocus { offered.insert(.focus) }
        if RestartPlanner.untouchable(row) == nil {
            if row.place != .vscode, row.sessionId != nil, hasTargets { offered.insert(.move) }
            if row.pid != nil { offered.insert(.stop) }
        }
        return offered
    }

    func isVisible(_ item: SessionItem) -> Bool {
        if needsYouOnly, item.state != .needsYou { return false }
        let text = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return true }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        if item.project.range(of: text, options: options) != nil { return true }
        return showsTitles && item.title?.range(of: text, options: options) != nil
    }

    func accountGroups(_ items: [SessionItem]) -> [SessionGroup] {
        let listed = Dictionary(accounts.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        func key(_ item: SessionItem) -> String {
            guard let id = item.accountId, listed[id] != nil || labels[id] != nil else { return "" }
            return id
        }
        let buckets = Dictionary(grouping: items, by: key)
        let keys = buckets.keys.sorted { lhs, rhs in
            if lhs.isEmpty || rhs.isEmpty { return rhs.isEmpty && !lhs.isEmpty }
            switch (listed[lhs], listed[rhs]) {
            case let (left?, right?): return left < right
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil):
                return (labels[lhs] ?? lhs).localizedStandardCompare(labels[rhs] ?? rhs) == .orderedAscending
            }
        }
        return keys.map { key in
            let items = buckets[key] ?? []
            return SessionGroup(id: "account:" + key, title: items.first?.accountLabel ?? SessionText.unknownAccount,
                                items: items)
        }
    }

    func projectGroups(_ items: [SessionItem]) -> [SessionGroup] {
        let buckets = Dictionary(grouping: items) { $0.cwd ?? "" }
        let keys = buckets.keys.sorted { lhs, rhs in
            if lhs.isEmpty || rhs.isEmpty { return rhs.isEmpty && !lhs.isEmpty }
            let order = SessionText.project(lhs).localizedStandardCompare(SessionText.project(rhs))
            return order == .orderedSame ? lhs < rhs : order == .orderedAscending
        }
        return keys.map { key in
            SessionGroup(id: "project:" + key, title: SessionText.project(key.isEmpty ? nil : key),
                         items: buckets[key] ?? [])
        }
    }

    func stateGroups(_ items: [SessionItem]) -> [SessionGroup] {
        let order: [SessionState] = [.needsYou, .working, .idle, .unknown, .endedUnexpectedly]
        return order.compactMap { state in
            let members = items.filter { $0.state == state }
            guard !members.isEmpty else { return nil }
            return SessionGroup(id: "state:" + state.rawValue, title: SessionText.state(state).text, items: members)
        }
    }

    /// The row, when it is listed and offers `action`; otherwise the notice says why (contract D4.0).
    func find(_ id: String, offering action: SessionRowAction) -> (RunningSession, SessionItem)? {
        guard let row = rows.first(where: { $0.id == id }) else {
            notice = SessionText.sessionGone
            return nil
        }
        let item = item(row)
        guard item.actions.contains(action) else {
            let why = row.state == .endedUnexpectedly ? "ended"
                : item.isBusy ? SessionText.alreadyBusy : "not available for this session"
            notice = line(item.project, why)
            return nil
        }
        return (row, item)
    }

    func moveLeftOut(_ row: RunningSession, _ item: SessionItem, target: SessionTarget, label: String) -> String {
        switch RestartPlanner.plan(row, target: target) {
        case .notRunning: "ended"
        case .alreadyOnTarget: "already on \(label)"
        case .notTouched(let reason): SessionText.why(reason)
        case .restartable: item.isBusy ? SessionText.alreadyBusy : "can't be moved here"
        }
    }

    func stopLeftOut(_ row: RunningSession, _ item: SessionItem) -> String {
        if row.state == .endedUnexpectedly { return "ended" }
        if let reason = RestartPlanner.untouchable(row) { return SessionText.why(reason) }
        return item.isBusy ? SessionText.alreadyBusy : "can't be stopped here"
    }

    func question(_ ids: [String], mayBeMidTurn: Int, lines: [String], stoppedBefore: Int = 0) -> StopQuestion {
        if ids.count == 1, let id = ids.first, let row = rows.first(where: { $0.id == id }) {
            return StopQuestion(title: "Stop \(item(row).project)?", message: "It may be in the middle of a turn.",
                                ids: ids, lines: lines, stoppedBefore: stoppedBefore)
        }
        return StopQuestion(title: "Stop \(ids.count) sessions?",
                            message: "\(mayBeMidTurn) may be in the middle of a turn.", ids: ids, lines: lines,
                            stoppedBefore: stoppedBefore)
    }

    func line(_ project: String, _ why: String) -> String {
        "\(project): \(why)."
    }

    static func compose(_ head: String?, _ lines: [Int: String]) -> String? {
        compose(head, lines.sorted { $0.key < $1.key }.map(\.value))
    }

    static func compose(_ head: String?, _ lines: [String]) -> String? {
        let parts = [head].compactMap { $0 } + lines
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    static func stoppedText(_ count: Int) -> String? {
        count > 0 ? "Stopped \(count)." : nil
    }

    static func focusProblem(_ result: ControlResult, project: String) -> String {
        result == .notFound ? "\(project)'s tab is gone." : "\(project) couldn't be brought forward."
    }
}
