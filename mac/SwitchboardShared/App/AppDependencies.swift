import Foundation

/// Turns *Launch at login* on or off; the app's implementation is `SMAppService`.
public protocol LoginItemControlling: Sendable {
    func setEnabled(_ enabled: Bool) throws
}

/// Every side effect the app has, injected so tests run on a temp home with fakes (plan §2).
public struct AppDependencies: Sendable {
    public var root: FileSystemRoot
    public var environment: [String: String]
    public var keychain: any KeychainClient
    public var orcaCandidates: [URL]
    /// Runs `orca`, and `claude --version` for the doctor; a cancelled call stops its process (SIGTERM).
    public var orcaRunner: any ProcessRunner
    /// Where the doctor looks for `claude`, in order (contract DR2.2); empty finds none.
    public var claudeCandidates: [URL] = []
    /// How long `claude --version` may take before the doctor stops it (contract DR2.2).
    public var claudeVersionTimeout = Duration.seconds(10)
    /// The HTTP client for a proxy URL (nil: direct).
    public var makeHTTPClient: @Sendable (URL?) -> any HTTPClient
    public var clock: any WallClock
    public var scanner: any ProcessScanner
    public var signaller: any ProcessSignaller
    public var terminals: any TerminalController
    /// The pasteboard and Finder, for the dashboard's copy and reveal actions.
    public var workspace: any SessionsWorkspace
    public var notifier: any AppNotifier
    public var loginItem: any LoginItemControlling
    /// The Claude Desktop app, quit and opened around a Desktop switch.
    public var desktopApp: any DesktopAppControlling
    /// Receives already-redacted log lines; nil logs to the system log.
    public var logSink: (@Sendable (LogLevel, String) -> Void)?
    public var timeZone: TimeZone

    public init(root: FileSystemRoot, environment: [String: String], keychain: any KeychainClient,
                orcaCandidates: [URL], orcaRunner: any ProcessRunner,
                makeHTTPClient: @escaping @Sendable (URL?) -> any HTTPClient, clock: any WallClock,
                scanner: any ProcessScanner, signaller: any ProcessSignaller, terminals: any TerminalController,
                workspace: any SessionsWorkspace, notifier: any AppNotifier, loginItem: any LoginItemControlling,
                desktopApp: any DesktopAppControlling,
                logSink: (@Sendable (LogLevel, String) -> Void)?, timeZone: TimeZone) {
        self.root = root
        self.environment = environment
        self.keychain = keychain
        self.orcaCandidates = orcaCandidates
        self.orcaRunner = orcaRunner
        self.makeHTTPClient = makeHTTPClient
        self.clock = clock
        self.scanner = scanner
        self.signaller = signaller
        self.terminals = terminals
        self.workspace = workspace
        self.notifier = notifier
        self.loginItem = loginItem
        self.desktopApp = desktopApp
        self.logSink = logSink
        self.timeZone = timeZone
    }

    /// The real machine: the signed-in user's home, the system Keychain (read only), `orca`, `ps` and AppleScript.
    public static func live(notifier: any AppNotifier, loginItem: any LoginItemControlling,
                            desktopApp: any DesktopAppControlling) -> AppDependencies {
        let root = FileSystemRoot.currentUser()
        let runner = SystemProcessRunner()
        var dependencies = AppDependencies(
            root: root, environment: ProcessInfo.processInfo.environment, keychain: SystemKeychainClient(),
            orcaCandidates: BackendResolver.defaultCandidates(root: root), orcaRunner: TerminatingProcessRunner(),
            makeHTTPClient: { ProxyHTTPClient.client(proxy: $0) }, clock: SystemClock(),
            scanner: PSProcessScanner(runner: runner), signaller: POSIXSignaller(),
            terminals: AppleScriptTerminalController(runner: runner), workspace: FinderSessionsWorkspace(),
            notifier: notifier, loginItem: loginItem, desktopApp: desktopApp,
            logSink: nil, timeZone: .current)
        dependencies.claudeCandidates = [".claude/local/claude", ".local/bin/claude"]
            .map { root.home.appendingPathComponent($0) }
            + ["/opt/homebrew/bin/claude", "/usr/local/bin/claude"].map { URL(fileURLWithPath: $0) }
        return dependencies
    }

    func log(_ category: String) -> AppLog {
        AppLog(category: category, sink: logSink)
    }
}

/// The endpoint source, asked only while *Poll the usage endpoint* is on (contract U4.4).
struct OptInEndpointProvider: UsageProvider {
    let poller: UsageEndpointPoller
    let vault: Vault

    var source: UsageSource { .endpoint }

    func read(_ target: UsageTarget) async -> UsageSnapshot? {
        guard (try? await vault.settings().usageEndpoint) == true else { return nil }
        return await poller.read(target)
    }
}

/// The services the app runs, built once the Vault opened.
final class AppServices: Sendable {
    let vault: Vault
    let resolver: BackendResolver
    let profiles: ProfileManager
    let orcaSync: OrcaSync
    let provider: CodeProvider
    let monitor: UsageMonitor
    let registry: SessionRegistry
    let restarter: SessionRestarter
    let actions: SessionActions
    let integrations: [any OptInIntegration]
    let vscode: VSCodeEnvIntegration
    let addAccount: AddAccountFlow
    let desktop: DesktopProvider

    init(_ deps: AppDependencies) async throws {
        let root = deps.root
        let vault = try Vault(databaseURL: root.databaseFile)
        self.vault = vault
        let settings = (try? await vault.settings()) ?? AppSettings()
        resolver = BackendResolver(candidates: deps.orcaCandidates, runner: deps.orcaRunner, log: deps.log("backends"))
        profiles = ProfileManager(root: root, vault: vault, keychain: deps.keychain, environment: deps.environment,
                                  clock: deps.clock)
        orcaSync = OrcaSync(vault: vault, pointer: Pointer(root: root), clock: deps.clock, log: deps.log("orca-sync"))
        provider = CodeProvider(root: root, vault: vault, resolver: resolver, profiles: profiles, clock: deps.clock,
                                log: deps.log("code-provider"))
        let tokens = KeychainUsageTokenProvider(keychain: deps.keychain, home: root.home,
                                                environment: deps.environment, log: deps.log("usage"),
                                                clock: deps.clock)
        let poller = UsageEndpointPoller(tokens: tokens, clock: deps.clock, log: deps.log("usage"),
                                         makeClient: deps.makeHTTPClient)
        let providers: [any UsageProvider] = [
            OrcaUsageProvider(vault: vault, log: deps.log("usage")),
            StatusLineUsageProvider(root: root, clock: deps.clock),
            OptInEndpointProvider(poller: poller, vault: vault),
            DesktopTokenUsageProvider()
        ]
        monitor = UsageMonitor(vault: vault, chain: UsageSourceChain(providers: providers, clock: deps.clock),
                               thresholds: settings.notifyThresholds, log: deps.log("usage"))
        let registry = SessionRegistry(root: root, scanner: deps.scanner, clock: deps.clock) {
            (try? await vault.codeProfiles()) ?? []
        }
        self.registry = registry
        let reads = OrderedSessionReads { await registry.refresh() }
        let sessions: @Sendable () async -> [RunningSession] = { await reads.read() }
        restarter = SessionRestarter(sessions: sessions, signaller: deps.signaller, terminals: deps.terminals,
                                     clock: deps.clock, root: root)
        actions = SessionActions(sessions: sessions, signaller: deps.signaller, terminals: deps.terminals,
                                 clock: deps.clock)
        vscode = VSCodeEnvIntegration(root: root, clock: deps.clock)
        integrations = [ShellHookIntegration(root: root, clock: deps.clock), vscode,
                        StatusLineFeedIntegration(root: root, clock: deps.clock),
                        SessionHooksIntegration(root: root, clock: deps.clock)]
        addAccount = AddAccountFlow(root: root, vault: vault, profiles: profiles,
                                    steps: TerminalSignInSteps(terminals: deps.terminals))
        desktop = DesktopProvider(root: root, vault: vault, app: deps.desktopApp, clock: deps.clock,
                                  log: deps.log("desktop"))
    }
}

/// The running sessions as the restarter reads them, one read at a time and in call order: switches handled side by
/// side then classify in the order they happened, so an older switch can't retarget a newer one's restart (SR3.6).
actor OrderedSessionReads {
    private let source: @Sendable () async -> [RunningSession]
    private var last: Task<[RunningSession], Never>?

    init(_ source: @escaping @Sendable () async -> [RunningSession]) {
        self.source = source
    }

    func read() async -> [RunningSession] {
        let previous = last
        let task = Task { [source] in
            _ = await previous?.value
            return await source()
        }
        last = task
        return await task.value
    }
}
