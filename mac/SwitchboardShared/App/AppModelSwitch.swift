import Foundation

// Switching and what follows it (contract A2, A3).
extension AppModel {
    /// Switches Claude Code from the popover or a notification; a refusal or failure is posted (A3.2).
    public func switchCode(to accountId: String) async {
        await switchCode(to: accountId, origin: .switchboard)
    }

    /// *Switch Code to account N*: the N-th row of the Accounts tab, as listed once launched (contract A7.2, A7.3).
    public func switchCode(toListPosition position: Int) async {
        let launched = await launchedServices() != nil
        let notification: AppNotification
        if !launched {
            let reason = if case .failed(let text) = launchState { text } else { "Switchboard hasn't started." }
            notification = AppNotifications.shortcutFailed(position: position, error: reason)
        } else if let running = switchingAccountId {
            notification = AppNotifications.alreadySwitching(to: label(running))
        } else if accounts.isEmpty {
            // System default is always listed, so no rows means the store couldn't be read.
            notification = AppNotifications.shortcutFailed(position: position,
                                                           error: "Switchboard couldn't read its accounts.")
        } else if !accounts.indices.contains(position - 1) {
            notification = AppNotifications.noAccount(position: position, listed: accounts.count)
        } else {
            await switchCode(to: accounts[position - 1].id, origin: .shortcut)
            return
        }
        await deps.notifier.post(notification)
    }

    private func switchCode(to accountId: String, origin: ChangedBy) async {
        guard let services = await launchedServices(), switchingAccountId == nil else { return }
        switchingAccountId = accountId
        defer { switchingAccountId = nil }
        do {
            try await services.provider.switchTo(accountId: accountId, origin: origin)
            // The popover line is shared: only this switch's own earlier failure is cleared (A3.2).
            if message?.hasPrefix(Self.switchProblemPrefix) == true { message = nil }
        } catch {
            let text = Self.describe(switchError: error)
            message = Self.switchProblemPrefix + "\(label(accountId)): \(text)"
            await deps.notifier.post(AppNotifications.switchFailed(to: label(accountId), error: text))
            await reload()
        }
    }

    /// A notification button was chosen; one chosen while the app launches runs once it has launched.
    public func handleNotificationAction(_ action: NotificationAction, payload: [String: String]) async {
        switch action {
        case .switchAccount:
            guard let accountId = payload["accountId"] else { return }
            await switchCode(to: accountId)
        case .restart, .keep:
            guard let services = await launchedServices(), let raw = payload["switchId"],
                  let switchId = UUID(uuidString: raw), let names = askLabels.removeValue(forKey: switchId),
                  let report = await services.restarter.answer(switchId: switchId, restart: action == .restart)
            else { return }
            await deps.notifier.post(AppNotifications.switched(to: names.label, from: names.previous, report: report))
        }
    }

    /// A2.1. *On switch* can wait up to *Max wait*, so it runs in its own task and the next switch can join it (SR3.6).
    func handle(_ outcome: CodeSwitchOutcome) async {
        guard outcome.succeeded, let services else {
            markOutcomeHandled()
            return
        }
        let previousId = lastSwitchedAccountId
        lastSwitchedAccountId = outcome.accountId
        await reload()
        let previous = previousId == outcome.accountId ? nil : label(previousId)
        let label = label(outcome.accountId)
        var vscodeProblem: String?
        switch services.vscode.status() {
        case .installed:
            do {
                try services.vscode.apply(outcome.configDir.map { .profile($0) } ?? .systemDefault)
                if message?.hasPrefix(Self.vscodeProblemPrefix) == true { message = nil }
            } catch {
                log.error("VS Code environment not updated after the switch: \(error)")
                vscodeProblem = Self.vscodeProblemPrefix + Self.describe(error, home: deps.root.home)
            }
        case .needsAttention(let reason):
            // A hand edit or an unfinished install is the user's to settle; writing now would undo it (I0.2).
            vscodeProblem = Self.vscodeProblemPrefix + Self.shortened(reason, home: deps.root.home)
        case .notInstalled:
            break
        }
        if let vscodeProblem { message = vscodeProblem }
        switchSerial += 1
        let serial = switchSerial
        let change = SessionSwitch(id: UUID(), mode: settings.onSwitch, maxWait: Double(settings.restartMaxWaitSec),
                                   target: SessionTarget(configDir: outcome.configDir?.path))
        let notify = outcome.changedBy != .orca || settings.notifyOnOrcaSwitch
        let names = (label: label, previous: previous)
        onSwitchTasks[serial] = Task { [weak self] in
            let result = await services.restarter.handle(change)
            await self?.finish(result, serial: serial, names: names, notify: notify, vscodeProblem: vscodeProblem)
        }
    }

    private func finish(_ result: SwitchSessionsResult, serial: Int, names: (label: String, previous: String?),
                        notify: Bool, vscodeProblem: String?) async {
        defer {
            onSwitchTasks[serial] = nil
            markOutcomeHandled()
        }
        // A newer switch's notification has the same id; an older report must not replace it.
        let latest = serial == switchSerial
        switch result {
        case .report(let report):
            if notify, latest { await post(AppNotifications.switched(to: names.label, from: names.previous,
                                                                     report: report), adding: vscodeProblem) }
        case .ask(let switchId, let ids, let reloadVSCode):
            if ids.isEmpty || !notify {
                // Nothing to ask about, or asking is off for this switch: as *Keep*.
                _ = await services?.restarter.answer(switchId: switchId, restart: false)
                if notify, latest {
                    let report = SessionSwitchReport(outcomes: [:], reloadVSCode: reloadVSCode)
                    await post(AppNotifications.switched(to: names.label, from: names.previous, report: report),
                               adding: vscodeProblem)
                }
            } else if latest {
                askLabels = [switchId: names]
                await reloadSessions()
                let folders = ids.map { id in
                    runningSessions.first { $0.id == id }?.cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
                        ?? ""
                }
                await post(AppNotifications.ask(to: names.label, switchId: switchId, folders: folders,
                                                reloadVSCode: reloadVSCode), adding: vscodeProblem)
            }
        }
        await refreshUsage()
    }

    private func post(_ notification: AppNotification, adding line: String?) async {
        var notification = notification
        if let line { notification.body = notification.body.isEmpty ? line : notification.body + "\n" + line }
        await deps.notifier.post(notification)
    }

    /// Waits until `count` switch outcomes have been handled since launch.
    func outcomesHandled(atLeast count: Int) async {
        guard handledOutcomes < count else { return }
        await withCheckedContinuation { continuation in outcomeWaiters.append((count, continuation)) }
    }

    private func markOutcomeHandled() {
        handledOutcomes += 1
        let ready = outcomeWaiters.filter { $0.count <= handledOutcomes }
        outcomeWaiters.removeAll { $0.count <= handledOutcomes }
        for waiter in ready { waiter.continuation.resume() }
    }

    static let switchProblemPrefix = "Couldn't switch to "

    static func describe(switchError error: any Error) -> String {
        guard let error = error as? CodeSwitchError else { return "Something went wrong." }
        return switch error {
        case .invalidOrigin: "This switch isn't allowed."
        case .unknownAccount: "The account is no longer listed."
        case .removedInOrca: "The account was removed in Orca."
        case .noProfile: "The account has no Claude Code profile."
        case .profileMissing: "Profile missing — sign in again or remove."
        case .backendFailed(let text): "Orca didn't switch (\(text))."
        case .pointerFailed: "The active-account file couldn't be written."
        case .storeFailed: "Switchboard's data couldn't be saved."
        }
    }
}
