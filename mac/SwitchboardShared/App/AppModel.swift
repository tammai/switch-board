import Foundation
import Observation

/// Where the app stands after launch.
public enum LaunchState: Sendable, Equatable {
    case starting, ready
    /// The store couldn't be opened; the text says so in the popover.
    case failed(String)
}

/// The popover's tabs, in order (⌘1–5).
public enum PopoverTab: Int, CaseIterable, Sendable, Identifiable {
    case accounts, sessions, usage, activity, settings

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .accounts: "Accounts"
        case .sessions: "Sessions"
        case .usage: "Usage"
        case .activity: "Activity"
        case .settings: "Settings"
        }
    }
}

/// The composition root and the popover's view model: builds the services, runs the launch steps and the loops,
/// and turns what they report into what the popover, the menu bar icon and the notifications show (contract A1–A6).
@MainActor
@Observable
public final class AppModel {
    public var tab = PopoverTab.accounts
    public internal(set) var launchState = LaunchState.starting
    public internal(set) var accounts: [AccountRow] = []
    /// The Sessions tab and panel (contract D1–D6).
    public let sessionsDashboard: SessionsDashboard
    public internal(set) var usage: [UsageSummary] = []
    public internal(set) var activity: [ActivityRow] = []
    public internal(set) var settings = AppSettings()
    public internal(set) var integrations: [IntegrationToggle] = []
    public internal(set) var orcaStatus = "Not checked yet"
    public internal(set) var menuBarIcon = MenuBarIconState(initials: "S", ringFraction: nil, isCritical: false,
                                                           needsYouCount: 0)
    /// `Updated 09:12`, from the newest usage reading shown.
    public internal(set) var dataAge: String?
    /// The last problem worth telling the user about in the popover.
    public internal(set) var message: String?
    public internal(set) var addAccountStatus: String?
    public internal(set) var isWaitingForSignIn = false
    /// The account a popover, notification or shortcut switch is running for; nil when none runs.
    public internal(set) var switchingAccountId: String?
    public internal(set) var isRefreshing = false
    /// A Desktop operation waiting for the user to agree to quit Claude (contract D6.2).
    public internal(set) var desktopConfirmation: DesktopConfirmation?
    /// A Desktop operation is under way; every Desktop control waits for it.
    public internal(set) var isDesktopBusy = false
    /// Settings › Doctor's rows, from the last run (contract DR1.1).
    public internal(set) var doctorChecks: [DoctorCheck] = []
    /// `Last run HH:mm`; nil before the first run.
    public internal(set) var doctorRanAt: String?
    public internal(set) var isDoctorRunning = false
    /// The doctor run or fix under way; the next one waits for it.
    @ObservationIgnored var doctorTask: Task<Void, Never>?
    /// A `claude --version` the doctor stopped waiting for hasn't exited yet; none is started meanwhile.
    @ObservationIgnored var claudeVersionRunning = false

    let deps: AppDependencies
    let log: AppLog
    private(set) var services: AppServices?
    var loops: [Task<Void, Never>] = []
    var runningSessions: [RunningSession] = []
    /// Listed accounts as the dashboard offers them as move targets.
    var dashboardAccounts: [DashboardAccount] = []
    /// Labels of every account, hidden ones too, for Activity and notifications.
    var labels: [String: String] = [:]
    var activeAccountId = Account.systemId
    var integrationMessages: [IntegrationName: String] = [:]
    /// The labels an *Ask* notification was posted with, by switch id.
    var askLabels: [UUID: (label: String, previous: String?)] = [:]
    // Orca loop (A4.1).
    var orcaReconciled = false
    var orcaSeenNotRunning = false
    // Usage refreshes (A4.2): the newest run started or queued, and whether it is still waiting to start.
    var usageInFlight: Task<Void, Never>?
    var usageWaiting = false
    var usageRuns = 0
    // Switch outcomes handled, and who waits for a count of them.
    var handledOutcomes = 0
    var outcomeWaiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    /// The account of the last outcome handled, so a summary names the account switched from (A3.1).
    var lastSwitchedAccountId = Account.systemId
    /// Counts outcomes, so only the newest switch's notification is posted (A2.1).
    var switchSerial = 0
    var onSwitchTasks: [Int: Task<Void, Never>] = [:]
    /// Bumped when *Use Orca* changes, so an Orca step that began before the change doesn't record its result.
    var orcaGeneration = 0
    /// Settings saves run one at a time, each storing the latest settings (A6.1).
    var settingsSave: Task<Bool, Never>?
    var launching = false
    var launchWaiters: [CheckedContinuation<Void, Never>] = []

    public init(dependencies: AppDependencies) {
        deps = dependencies
        log = dependencies.log("app")
        sessionsDashboard = SessionsDashboard(workspace: dependencies.workspace, timeZone: dependencies.timeZone)
    }

    /// The app on the real machine.
    public static func live(notifier: any AppNotifier, loginItem: any LoginItemControlling,
                            desktopApp: any DesktopAppControlling) -> AppModel {
        AppModel(dependencies: .live(notifier: notifier, loginItem: loginItem, desktopApp: desktopApp))
    }

    /// Runs the launch steps (contract A1.1); with `startLoops`, then keeps Orca, usage and sessions current.
    public func launch(startLoops: Bool = true) async {
        guard launchState == .starting, !launching else { return }
        launching = true
        defer { endLaunch() }
        let services: AppServices
        do {
            services = try await AppServices(deps)
        } catch {
            log.error("launch: the store couldn't be opened (\(error))")
            launchState = .failed("Switchboard couldn't open its data in Application Support. "
                                  + "Check that the folder can be written, then quit and open Switchboard again.")
            return
        }
        self.services = services
        sessionsDashboard.connect(actions: services.actions, restarter: services.restarter)
        settings = (try? await services.vault.settings()) ?? AppSettings()
        await services.provider.repairPointer()
        showDesktopRecovery(await services.desktop.recoverInterruptedOperation())
        await tickOrca()
        await refreshUsage()
        await reloadSessions()
        await reload()
        lastSwitchedAccountId = activeAccountId
        launchState = .ready
        // Subscribed only now, so nothing the launch steps did reaches VS Code or running sessions (A1.1).
        let outcomes = await services.provider.outcomes()
        loops.append(Task { [weak self] in
            for await outcome in outcomes {
                guard let self else { return }
                await self.handle(outcome)
            }
        })
        if startLoops { startLoopTasks(services) }
    }

    private func endLaunch() {
        launching = false
        let waiters = launchWaiters
        launchWaiters = []
        for waiter in waiters { waiter.resume() }
    }

    /// The services once launch has finished; nil when it failed.
    func launchedServices() async -> AppServices? {
        if launchState == .starting {
            await withCheckedContinuation { continuation in launchWaiters.append(continuation) }
        }
        return services
    }

    /// Stops every loop.
    public func shutdown() {
        for task in loops + Array(onSwitchTasks.values) { task.cancel() }
        loops = []
        onSwitchTasks = [:]
        let waiters = outcomeWaiters
        outcomeWaiters = []
        for waiter in waiters { waiter.continuation.resume() }
    }

    /// Reads the store into what the popover shows.
    func reload() async {
        guard let services else { return }
        let vault = services.vault
        let now = deps.clock.now()
        let listed: [Account]
        let everyone: [Account]
        do {
            listed = try await services.provider.accounts()
            everyone = try await vault.accounts(includingRemoved: true)
            activeAccountId = try await vault.activeState(.code)?.accountId ?? Account.systemId
        } catch {
            // What was shown stays: an empty list would read as "no accounts".
            log.error("reload: the store couldn't be read (\(error))")
            message = Self.readProblem
            return
        }
        if message == Self.readProblem { message = nil }
        labels = Dictionary(everyone.map { ($0.id, $0.label) }, uniquingKeysWith: { first, _ in first })
        var rows: [AccountRow] = []
        var summaries: [UsageSummary] = []
        var activeUsage: UsageSnapshot?
        var newest: Date?
        var dashboard: [DashboardAccount] = []
        let desktopActiveId = try? await vault.activeState(.desktop)?.accountId
        for account in listed {
            let profile = account.id == Account.systemId ? nil : try? await vault.codeProfile(accountId: account.id)
            let usage = await shownUsage(account.id, vault: vault, now: now)
            if account.id == activeAccountId { activeUsage = usage }
            dashboard.append(DashboardAccount.make(account, profile: profile))
            if let fetched = usage?.fetchedAt, usage?.status != .unknown { newest = max(newest ?? fetched, fetched) }
            var row = AccountRow.make(account: account, profileStatus: profile?.status, usage: usage,
                                      isActive: account.id == activeAccountId, now: now, timeZone: deps.timeZone)
            row.applyDesktop(isActive: account.id == desktopActiveId,
                             login: try? await vault.desktopLogin(accountId: account.id))
            rows.append(row)
            summaries.append(await summary(account, usage: usage, vault: vault, now: now))
        }
        accounts = rows
        dashboardAccounts = dashboard
        refreshDashboard()
        usage = summaries
        dataAge = newest.map { "Updated " + TimeText.clock($0, timeZone: deps.timeZone) }
        let events = (try? await vault.recentSwitchEvents(limit: 20)) ?? []
        activity = events.map { ActivityRow.make($0, labels: labels, timeZone: deps.timeZone) }
        menuBarIcon = MenuBarIconState.make(active: listed.first { $0.id == activeAccountId }, usage: activeUsage,
                                            sessions: runningSessions)
        integrations = services.integrations.map(toggle)
    }

    /// The newest reading stored for an account, with its age applied (U4.2).
    private func shownUsage(_ accountId: String, vault: Vault, now: Date) async -> UsageSnapshot? {
        guard var snapshot = try? await vault.latestUsage(accountId: accountId) else { return nil }
        let interval = UsageTarget.pollInterval(settings: settings, sessionsRunning: hasRunningSession(accountId))
        snapshot.status = UsageStaleness.status(of: snapshot, now: now, interval: interval)
        return snapshot
    }

    private func summary(_ account: Account, usage: UsageSnapshot?, vault: Vault, now: Date) async -> UsageSummary {
        let weekAgo = now.addingTimeInterval(-7 * 86_400)
        let history = (try? await vault.usageHistory(accountId: account.id, since: weekAgo)) ?? []
        let points = history
            .compactMap { row in row.sevenDayPct.map { UsageSummary.Point(date: row.fetchedAt, pct: $0) } }
            .sorted { $0.date < $1.date }
        var resets: [String] = []
        if let reset = usage?.fiveHourResetsAt, reset > now {
            resets.append("5-hour resets " + TimeText.moment(reset, now: now, timeZone: deps.timeZone))
        }
        if let reset = usage?.sevenDayResetsAt, reset > now {
            resets.append("Weekly resets " + TimeText.moment(reset, now: now, timeZone: deps.timeZone))
        }
        return UsageSummary(id: account.id, label: account.label, points: points, resets: resets)
    }

    private func toggle(_ integration: any OptInIntegration) -> IntegrationToggle {
        let status = integration.status()
        var message = integrationMessages[integration.name]
        if case .needsAttention(let reason) = status, message == nil { message = reason }
        return IntegrationToggle(name: integration.name, title: IntegrationToggle.title(integration.name),
                                 isOn: status != .notInstalled, message: message)
    }

    /// One rule for "this account has a session running" (U4.2): ended sessions don't count.
    func hasRunningSession(_ accountId: String) -> Bool {
        runningSessions.contains { $0.accountId == accountId && $0.state != .endedUnexpectedly }
    }

    func label(_ accountId: String) -> String {
        labels[accountId] ?? (accountId == Account.systemId ? "System default" : accountId)
    }
}

// MARK: Settings, integrations and adding an account (contract A6)

extension AppModel {
    /// Installs or uninstalls an integration; a refusal is shown beside its toggle.
    public func setIntegration(_ name: IntegrationName, on enabled: Bool) async {
        guard let services, let integration = services.integrations.first(where: { $0.name == name }) else { return }
        do {
            if enabled { try integration.install() } else { try integration.uninstall() }
            integrationMessages[name] = nil
        } catch {
            log.error("integration \(name.rawValue) \(enabled ? "install" : "uninstall") refused: \(error)")
            integrationMessages[name] = Self.describe(error, home: deps.root.home)
        }
        await reload()
    }

    /// Changes settings at once and stores them; saves run one at a time, each storing the settings as they are
    /// then, so changes made together are all kept (A6.1).
    public func updateSettings(_ change: (inout AppSettings) -> Void) async {
        guard let services else { return }
        let before = settings
        change(&settings)
        refreshDashboard()
        if settings.useOrca != before.useOrca {
            orcaReconciled = false
            orcaGeneration += 1
        }
        let previous = settingsSave
        let save = Task { [weak self] () -> Bool in
            _ = await previous?.value
            guard let self else { return false }
            do {
                try await services.vault.save(self.settings)
                return true
            } catch {
                self.log.error("settings not saved: \(error)")
                self.message = "Settings couldn't be saved."
                return false
            }
        }
        settingsSave = save
        if await save.value, message == "Settings couldn't be saved." { message = nil }
    }

    /// Asks the login item first; the setting is stored only when that worked.
    public func setLaunchAtLogin(_ enabled: Bool) async {
        do {
            try deps.loginItem.setEnabled(enabled)
        } catch {
            log.error("launch at login not changed: \(error)")
            message = "Launch at login couldn't be changed in System Settings."
            return
        }
        await updateSettings { $0.launchAtLogin = enabled }
    }

    /// Creates a profile and opens Terminal for the user to sign in (contract K4).
    public func startAddAccount(label: String) async {
        guard let services else { return }
        show(await services.addAccount.start(label: label))
    }

    /// Checks whether the sign-in finished.
    public func checkAddAccount() async {
        guard let services else { return }
        show(await services.addAccount.check())
        await reload()
    }

    public func cancelAddAccount() async {
        guard let services else { return }
        show(await services.addAccount.cancel())
    }

    private func show(_ phase: AddAccountPhase) {
        isWaitingForSignIn = false
        switch phase {
        case .idle, .cancelled:
            addAccountStatus = nil
        case .waitingForSignIn:
            isWaitingForSignIn = true
            addAccountStatus = "Sign in to Claude in the Terminal window, then choose Check."
        case .added(let account):
            addAccountStatus = "Added \(account.label)."
        case .refused(let existing):
            addAccountStatus = "This login is already listed as \(label(existing)). Rename that account instead."
        case .failed(.terminal):
            addAccountStatus = "Terminal couldn't be opened. Allow Switchboard to control Terminal and try again."
        case .failed:
            addAccountStatus = "The account couldn't be added."
        }
    }

    static let readProblem = "Switchboard couldn't read its data; what's shown may be out of date."
    static let vscodeProblemPrefix = "VS Code wasn't updated: "
    static let usageProblem = "Usage couldn't be refreshed: Switchboard couldn't read its accounts."

    /// Paths under the home as `~/…`.
    static func shortened(_ text: String, home: URL) -> String {
        text.replacingOccurrences(of: home.path + "/", with: "~/")
    }

    static func describe(_ error: any Error, home: URL) -> String {
        func shown(_ path: String) -> String { shortened(path, home: home) }
        guard let error = error as? IntegrationError else { return "The change couldn't be made." }
        return switch error {
        case .notInstalled: "It isn't installed."
        case .editedByHand(let path): "Switchboard's lines in \(shown(path)) were changed by hand; nothing was changed."
        case .userOwned(let path): "\(shown(path)) already has its own setting; Switchboard left it as it is."
        case .unsupportedFile(let path): "\(shown(path)) can't be edited safely; nothing was changed."
        case .invalidPointer: "The active-account file doesn't name a folder; switch accounts once, then try again."
        case .fileEdit(let path, _): "\(shown(path)) couldn't be changed; nothing was changed."
        }
    }
}
