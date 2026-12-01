import Foundation

/// How a doctor check came out (contract DR1.1).
public enum DoctorState: Sendable, Equatable {
    case passed, warning, problem
}

/// A fix the doctor may apply: only Switchboard's own state (contract DR3).
public enum DoctorFix: Sendable, Equatable {
    case repairPointer, finishDesktopRecovery
}

/// One row of Settings › Doctor.
public struct DoctorCheck: Sendable, Identifiable, Equatable {
    public let id: String
    public let title: String
    public let state: DoctorState
    public let detail: String
    public let fix: DoctorFix?

    init(_ id: String, _ title: String, _ state: DoctorState, _ detail: String, fix: DoctorFix? = nil) {
        self.id = id
        self.title = title
        self.state = state
        self.detail = detail
        self.fix = fix
    }
}

// Settings › Run doctor (contract DR1–DR3).
extension AppModel {
    /// Runs every check; writes nothing (DR1.2). A call while a run or a fix is under way waits for it, then runs.
    public func runDoctor() async {
        await inDoctorOrder { await self.doctorPass() }
    }

    /// Applies `fix`, then runs the doctor again (DR3); waits for a run or fix under way first.
    public func applyDoctorFix(_ fix: DoctorFix) async {
        await inDoctorOrder {
            await self.apply(fix)
            await self.doctorPass()
        }
    }

    /// Runs `work` after every doctor run or fix started before it.
    private func inDoctorOrder(_ work: @escaping @MainActor () async -> Void) async {
        guard await launchedServices() != nil else { return }
        while let running = doctorTask { await running.value }
        isDoctorRunning = true
        // The task clears itself before it completes, so whoever waits on it sees it gone when it resumes.
        let task = Task { @MainActor in
            await work()
            self.doctorTask = nil
            self.isDoctorRunning = false
        }
        doctorTask = task
        await task.value
    }

    private func apply(_ fix: DoctorFix) async {
        guard let services = await launchedServices() else { return }
        switch fix {
        case .repairPointer:
            await services.provider.repairPointer()
        case .finishDesktopRecovery:
            // Like every Desktop control, the fix waits for a Desktop operation under way (D6.2).
            guard !isDesktopBusy else {
                showDesktopRecovery(.busy)
                return
            }
            isDesktopBusy = true
            defer { isDesktopBusy = false }
            showDesktopRecovery(await services.desktop.recoverInterruptedOperation())
        }
        await reload()
    }

    private func doctorPass() async {
        guard let services = await launchedServices() else { return }
        var checks = [await orcaCheck(services), await claudeCodeCheck(), await claudeDesktopCheck(services),
                      await pointerCheck(services)]
        checks += await profileChecks(services)
        checks += services.integrations.map(integrationCheck)
        let home = deps.root.home
        doctorChecks = checks.map { check in
            DoctorCheck(check.id, check.title, check.state,
                        Redaction.redact(Self.shortened(check.detail, home: home)), fix: check.fix)
        }
        doctorRanAt = "Last run " + TimeText.clock(deps.clock.now(), timeZone: deps.timeZone)
    }

    /// Text from another program, made fit for a row: escape sequences and control characters removed, secrets
    /// redacted, then cut to `limit` (DR1.4, DR2.2).
    static func shownOutput(_ text: String, limit: Int) -> String {
        // CSI sequences, OSC sequences (ended by BEL or ESC \), then any other two-character escape.
        let plain = text
            .replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\u{1B}\\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\\\)?", with: "",
                                  options: .regularExpression)
            .replacingOccurrences(of: "\u{1B}[@-_]", with: "", options: .regularExpression)
        let printable = String(String.UnicodeScalarView(plain.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !Self.bidiControls.contains($0.value)
        }))
        return String(Redaction.redact(printable).prefix(limit)).trimmingCharacters(in: .whitespaces)
    }

    private static let bidiControls: Set<UInt32> = [0x200E, 0x200F, 0x202A, 0x202B, 0x202C, 0x202D, 0x202E,
                                                     0x2066, 0x2067, 0x2068, 0x2069]

    // MARK: Checks (DR2)

    private func orcaCheck(_ services: AppServices) async -> DoctorCheck {
        let title = "Orca"
        return switch await services.resolver.resolve(useOrca: settings.useOrca) {
        case .off: DoctorCheck("orca", title, .passed, "Off in Settings")
        case .notInstalled: DoctorCheck("orca", title, .passed, "Not installed")
        case .running(let runtime): DoctorCheck("orca", title, .passed, "Orca \(runtime.version) is running")
        case .installedNotRunning(.unsupportedVersion(let shown)):
            DoctorCheck("orca", title, .problem, "Orca \(Self.shownOutput(shown, limit: 40)) is older than "
                + "\(OrcaVersion.minimumSupported); update Orca")
        case .installedNotRunning: DoctorCheck("orca", title, .warning, "Installed, not running")
        }
    }

    private func claudeCodeCheck() async -> DoctorCheck {
        let title = "Claude Code"
        guard let executable = deps.claudeCandidates.first(where: Self.isExecutableFile) else {
            return DoctorCheck("claude-code", title, .warning,
                               "Not found in ~/.claude/local, ~/.local/bin, /opt/homebrew/bin or /usr/local/bin")
        }
        guard !claudeVersionRunning else {
            return DoctorCheck("claude-code", title, .warning,
                               "Couldn't read its version: an earlier run hasn't exited")
        }
        let result: ProcessResult
        switch await version(of: executable) {
        case .finished(let finished): result = finished
        case .timedOut: return DoctorCheck("claude-code", title, .warning, "Couldn't read its version")
        case .didNotStart:
            return DoctorCheck("claude-code", title, .warning, "Couldn't check: \(executable.path) didn't start")
        }
        let firstLine = (result.exitCode == 0 ? result.stdoutText : nil)?
            .split(whereSeparator: \.isNewline).first.map(String.init)
        let line = firstLine.map { Self.shownOutput($0, limit: 80) } ?? ""
        guard !line.isEmpty else { return DoctorCheck("claude-code", title, .warning, "Couldn't read its version") }
        return DoctorCheck("claude-code", title, .passed, line)
    }

    /// A regular file (after symlinks) that can be run.
    private static func isExecutableFile(_ url: URL) -> Bool {
        let resolved = url.resolvingSymlinksInPath()
        let type = (try? FileManager.default.attributesOfItem(atPath: resolved.path))?[.type] as? FileAttributeType
        return type == .typeRegular && FileManager.default.isExecutableFile(atPath: resolved.path)
    }

    /// `<executable> --version` within the timeout. Never waits for a process that ignores SIGTERM: it is left to
    /// exit on its own, and none is started until it has.
    private func version(of executable: URL) async -> VersionOutcome {
        let runner = deps.orcaRunner
        let timeout = deps.claudeVersionTimeout
        claudeVersionRunning = true
        return await withCheckedContinuation { continuation in
            let first = FirstOutcome(continuation)
            let work = Task { @MainActor [weak self] in
                let outcome: VersionOutcome
                do {
                    outcome = .finished(try await runner.run(executable, arguments: ["--version"], environment: nil))
                } catch {
                    outcome = .didNotStart
                }
                self?.claudeVersionRunning = false
                first.resume(outcome)
            }
            first.setTimer(Task {
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                // Cancelling stops the process with SIGTERM; the doctor goes on without waiting for it to exit.
                work.cancel()
                first.resume(.timedOut)
            })
        }
    }

    private func claudeDesktopCheck(_ services: AppServices) async -> DoctorCheck {
        let title = "Claude Desktop"
        guard !isDesktopBusy else {
            return DoctorCheck("claude-desktop", title, .warning, "A Claude Desktop change is running")
        }
        let files = services.desktop.files
        if files.hasJournal {
            return DoctorCheck("claude-desktop", title, .problem,
                               "A Desktop switch was interrupted. Quit Claude, then choose Fix to put the login back.",
                               fix: .finishDesktopRecovery)
        }
        guard let version = await deps.desktopApp.version() else {
            return DoctorCheck("claude-desktop", title, .passed, "Not installed")
        }
        if files.kind(of: files.dataDir) != .absent {
            do {
                try files.checkShape(of: files.dataDir, named: "Claude's data folder")
            } catch DesktopError.needsUpdate(let what) {
                return DoctorCheck("claude-desktop", title, .warning,
                                   "Its files aren't in a shape Switchboard knows (\(what))")
            } catch {
                return DoctorCheck("claude-desktop", title, .warning, "Couldn't check: its files can't be read")
            }
        }
        return DoctorCheck("claude-desktop", title, .passed, "Claude Desktop \(Self.shownOutput(version, limit: 40))")
    }

    private func pointerCheck(_ services: AppServices) async -> DoctorCheck {
        let title = "Active account file"
        return switch await services.provider.pointerHealth() {
        case .follows(let accountId): DoctorCheck("pointer", title, .passed, "Follows \(label(accountId))")
        case .differs(let accountId):
            DoctorCheck("pointer", title, .problem, "Doesn't follow \(label(accountId))", fix: .repairPointer)
        case .noUsableProfile(let accountId):
            DoctorCheck("pointer", title, .warning, "\(label(accountId)) has no usable profile")
        case .unknown: DoctorCheck("pointer", title, .warning, "Couldn't check: Switchboard's data can't be read")
        }
    }

    private func profileChecks(_ services: AppServices) async -> [DoctorCheck] {
        let listed: [Account]
        do {
            listed = try await services.provider.accounts()
        } catch {
            return [DoctorCheck("profiles", "Claude Code profiles", .warning,
                                "Couldn't check: Switchboard's data can't be read")]
        }
        var checks: [DoctorCheck] = []
        for account in listed where account.id != Account.systemId {
            checks.append(await profileCheck(account, services))
        }
        return checks
    }

    private func profileCheck(_ account: Account, _ services: AppServices) async -> DoctorCheck {
        let id = "profile-\(account.id)"
        let title = "Claude Code: \(account.label)"
        let stored: CodeProfile?
        do {
            stored = try await services.vault.codeProfile(accountId: account.id)
        } catch {
            return DoctorCheck(id, title, .warning, "Couldn't check: Switchboard's data can't be read")
        }
        guard let profile = stored else { return DoctorCheck(id, title, .problem, "No profile") }
        do {
            let configDir = URL(fileURLWithPath: profile.configDir)
            return switch try await services.profiles.status(of: account, configDir: configDir) {
            case .ready: DoctorCheck(id, title, .passed, "Signed in")
            case .needsSignIn:
                DoctorCheck(id, title, .warning, account.owner == .orca ? "Sign in again in Orca" : "Sign in again")
            case .missing: DoctorCheck(id, title, .problem, "Profile folder missing")
            }
        } catch {
            return DoctorCheck(id, title, .warning, "Couldn't check: the Keychain didn't answer")
        }
    }

    private func integrationCheck(_ integration: any OptInIntegration) -> DoctorCheck {
        let id = "integration-\(integration.name.rawValue)"
        let title = IntegrationToggle.title(integration.name)
        return switch integration.status() {
        case .installed: DoctorCheck(id, title, .passed, "On")
        case .notInstalled: DoctorCheck(id, title, .passed, "Off")
        case .needsAttention(let reason):
            DoctorCheck(id, title, .warning, "\(reason). Turn it off and on under Integrations above.")
        }
    }
}

/// How `claude --version` ended for the doctor.
enum VersionOutcome: Sendable {
    case finished(ProcessResult), didNotStart, timedOut
}

/// Resumes a continuation with the first outcome it is given, dropping later ones, and then stops the timer.
private final class FirstOutcome: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<VersionOutcome, Never>?
    private var timer: Task<Void, Never>?

    init(_ continuation: CheckedContinuation<VersionOutcome, Never>) {
        self.continuation = continuation
    }

    func setTimer(_ task: Task<Void, Never>) {
        lock.lock()
        let resolved = continuation == nil
        if !resolved { timer = task }
        lock.unlock()
        if resolved { task.cancel() }
    }

    func resume(_ outcome: VersionOutcome) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        let pending = timer
        timer = nil
        lock.unlock()
        waiting?.resume(returning: outcome)
        pending?.cancel()
    }
}
