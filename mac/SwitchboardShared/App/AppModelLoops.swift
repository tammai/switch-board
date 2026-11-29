import Foundation

// Orca, usage and sessions loops (contract A4).
extension AppModel {
    static let usageIntervalSeconds = 60.0

    func startLoopTasks(_ services: AppServices) {
        let clock = deps.clock
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                let seconds = Double(max(5, await self?.settings.orcaPollSec ?? 30))
                do { try await clock.sleep(seconds: seconds) } catch { return }
                await self?.tickOrca()
            }
        })
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                do { try await clock.sleep(seconds: Self.usageIntervalSeconds) } catch { return }
                await self?.refreshUsage()
            }
        })
        let updates = services.registry.updates(every: 1)
        loops.append(Task { [weak self] in
            for await rows in updates {
                guard let self else { return }
                await self.apply(sessions: rows)
            }
        })
    }

    /// One Orca step (A4.1): reconcile once per run of Orca, then sync, always through `CodeProvider`.
    func tickOrca() async {
        guard let services else { return }
        let generation = orcaGeneration
        let state = await services.resolver.resolve(useOrca: settings.useOrca)
        guard generation == orcaGeneration else { return }
        orcaStatus = Self.text(state)
        guard case .running = state else {
            orcaReconciled = false
            // Only Orca saying it isn't running (or isn't there) counts: a failed check or *Use Orca* off says
            // nothing about Orca starting later (K3.4).
            switch state {
            case .notInstalled, .installedNotRunning(.appNotRunning): orcaSeenNotRunning = true
            default: break
            }
            return
        }
        if orcaReconciled {
            _ = await services.provider.syncOrca(sync: services.orcaSync)
        } else {
            let result = await services.provider.reconcileWithOrca(sync: services.orcaSync,
                                                                   pushPending: orcaSeenNotRunning)
            if generation == orcaGeneration {
                orcaReconciled = result != .readFailed && result != .orcaNotRunning
                if orcaReconciled { orcaSeenNotRunning = false }
            }
        }
        await reload()
    }

    /// The popover's Refresh: usage now, and Orca's list soon (K1.10).
    public func refresh() async {
        guard let services, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        if orcaReconciled { _ = await services.provider.triggerOrcaSync(sync: services.orcaSync) }
        await refreshUsage()
        await reloadSessions()
    }

    /// Refreshes usage; asked while a refresh runs, it joins the one queued after it (A4.2).
    func refreshUsage() async {
        if usageWaiting, let queued = usageInFlight {
            await queued.value
            return
        }
        let previous = usageInFlight
        usageWaiting = previous != nil
        let task = Task { [weak self] in
            await previous?.value
            guard let self else { return }
            self.usageWaiting = false
            await self.runUsage()
        }
        usageInFlight = task
        await task.value
    }

    private func runUsage() async {
        guard let services else { return }
        usageRuns += 1
        let targets: [UsageTarget]
        do {
            targets = try await usageTargets()
        } catch {
            log.error("usage: accounts couldn't be read (\(error))")
            message = Self.usageProblem
            return
        }
        if message == Self.usageProblem { message = nil }
        let events = await services.monitor.refresh(targets)
        // Reloaded first, so the notifications name accounts added since the last reload.
        await reload()
        for event in events {
            let suggested = event.suggestedAccountId.map(label)
            await deps.notifier.post(AppNotifications.threshold(event, label: label(event.accountId),
                                                               suggestedLabel: suggested))
        }
    }

    /// Every listed account with its config dir and poll interval (A4.2).
    func usageTargets() async throws -> [UsageTarget] {
        guard let services else { return [] }
        var targets: [UsageTarget] = []
        for account in try await services.provider.accounts() {
            let interval = UsageTarget.pollInterval(settings: settings, sessionsRunning: hasRunningSession(account.id))
            if account.id == Account.systemId {
                targets.append(UsageTarget(accountId: account.id, configDir: deps.root.claudeDefaultDir,
                                           pollInterval: interval))
            } else if let profile = try await services.vault.codeProfile(accountId: account.id) {
                targets.append(UsageTarget(accountId: account.id, configDir: URL(fileURLWithPath: profile.configDir),
                                           pollInterval: interval, configDirPath: profile.configDir))
            } else {
                targets.append(UsageTarget(accountId: account.id, configDir: nil, pollInterval: interval))
            }
        }
        return targets
    }

    /// Reads the running sessions once.
    func reloadSessions() async {
        guard let services else { return }
        apply(sessions: await services.registry.refresh())
    }

    func apply(sessions rows: [RunningSession]) {
        runningSessions = rows
        refreshDashboard()
        menuBarIcon.needsYouCount = sessionsDashboard.needsYouCount
    }

    func refreshDashboard() {
        sessionsDashboard.update(sessions: runningSessions, accounts: dashboardAccounts, labels: labels,
                                 settings: settings)
    }

    static func text(_ state: OrcaState) -> String {
        switch state {
        case .off: "Off"
        case .notInstalled: "Not installed"
        case .installedNotRunning(.unsupportedVersion(let version)): "Installed, version \(version) not supported"
        case .installedNotRunning: "Installed, not running"
        case .running(let runtime): "Running, version \(runtime.version)"
        }
    }
}
