import Foundation

/// How Switchboard learns about changes in Orca.
public enum ChangeSignal: String, Sendable {
    case subscribe, polling
}

/// Gate for Orca's internal RPC (`accounts.subscribe`, `accounts.selectClaude`).
public enum OrcaRPC {
    /// No version has a verified RPC interface yet, and its auth needs a secret this app may not read, so the CLI is
    /// used for every version until spike S10 says otherwise **[verify S10]**.
    public static func isAvailable(version: OrcaVersion) -> Bool { false }
}

/// A running Orca Switchboard may delegate to.
public struct OrcaRuntime: Sendable, Equatable {
    /// The `orca` executable found.
    public let executable: URL
    /// Orca's version.
    public let version: OrcaVersion
    /// How changes are noticed.
    public let changeSignal: ChangeSignal
}

/// Whether Orca can take Claude Code switches (SPEC §4c, contract B1).
public enum OrcaState: Sendable, Equatable {
    /// The setting *Use Orca when available* is off.
    case off
    /// No `orca` executable at the known places.
    case notInstalled
    /// Installed, but not answering as a running, supported Orca; why is attached.
    case installedNotRunning(OrcaError)
    /// Running and supported.
    case running(OrcaRuntime)
}

/// Decides between Orca and native switching, re-checking Orca each time it is asked.
public actor BackendResolver {
    /// Where an installed Orca keeps its CLI: the system Applications folder, then the user's.
    public static func defaultCandidates(root: FileSystemRoot) -> [URL] {
        let bundlePath = "Applications/Orca.app/Contents/Resources/bin/orca"
        return [URL(fileURLWithPath: "/" + bundlePath), root.home.appendingPathComponent(bundlePath)]
    }

    /// The result of the last check.
    public private(set) var state: OrcaState = .notInstalled

    private let candidates: [URL]
    private let runner: any ProcessRunner
    private let timeout: Duration
    private let log: AppLog

    /// A resolver looking for `orca` at `candidates`, in order.
    public init(candidates: [URL], runner: any ProcessRunner = TerminatingProcessRunner(),
                timeout: Duration = .seconds(5), log: AppLog = AppLog(category: "backends")) {
        self.candidates = candidates
        self.runner = runner
        self.timeout = timeout
        self.log = log
    }

    /// Re-checks Orca with `orca status --json` (on launch, Orca launch or quit, before a switch, after an update).
    public func resolve(useOrca: Bool) async -> OrcaState {
        // A cancelled check says nothing about Orca, so the last state stands.
        guard let checked = await check(useOrca: useOrca) else { return state }
        state = checked
        return checked
    }

    /// The backend for switching to `account`, after a fresh check (contract B3.1).
    public func backend(for account: Account, useOrca: Bool) async -> any CodeBackend {
        // Orca must also leave its own account for System default, or its next list would switch Switchboard back.
        guard case .running(let runtime) = await resolve(useOrca: useOrca), account.owner != .switchboard else {
            return NativeBackend()
        }
        return OrcaBackend(cli: cli(at: runtime.executable))
    }

    private func check(useOrca: Bool) async -> OrcaState? {
        guard useOrca else { return .off }
        guard let executable = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            return .notInstalled
        }
        let cli = cli(at: executable)
        let status: OrcaStatusResult
        do {
            status = try cli.decode(OrcaStatusResult.self, from: try await cli.run(["status", "--json"]))
        } catch is CancellationError {
            return nil
        } catch let error as OrcaError {
            return .installedNotRunning(error)
        } catch {
            return .installedNotRunning(.launchFailed)
        }
        guard status.app.running, status.runtime.reachable else {
            log.info("Orca is installed but not running")
            return .installedNotRunning(.appNotRunning)
        }
        guard let version = OrcaVersion(status.runtime.appVersion), version >= .minimumSupported else {
            let shown = Redaction.redact(status.runtime.appVersion)
            log.error("Orca \(shown) is not a supported version; switching natively")
            return .installedNotRunning(.unsupportedVersion(shown))
        }
        let signal: ChangeSignal = OrcaRPC.isAvailable(version: version) ? .subscribe : .polling
        return .running(OrcaRuntime(executable: executable, version: version, changeSignal: signal))
    }

    private func cli(at executable: URL) -> OrcaCLI {
        OrcaCLI(executable: executable, runner: runner, timeout: timeout, log: log)
    }
}
