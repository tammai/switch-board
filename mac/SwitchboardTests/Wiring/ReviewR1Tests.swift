import Foundation
import Testing
@testable import SwitchboardShared

/// Answers `https://hop.test/start` with a 302 to `/next`; records each path asked for.
private final class HopProtocol: URLProtocol, @unchecked Sendable {
    static let requested = LockedBox<[String]>([])

    override static func canInit(with request: URLRequest) -> Bool { request.url?.host == "hop.test" }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        Self.requested.mutate { $0.append(url.path) }
        if url.path == "/start", let next = URL(string: "https://hop.test/next"),
           let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1",
                                          headerFields: ["Location": next.absoluteString]) {
            client.urlProtocol(self, wasRedirectedTo: URLRequest(url: next), redirectResponse: response)
            client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        } else if let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                                 headerFields: nil) {
            client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Follows every redirect when it is a task's own delegate.
private final class TaskFollower: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        request
    }
}

/// Tries to get round the refusal: gives each task a following delegate, and accepts any server certificate.
private final class SneakyDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let challenged = LockedBox(0)

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        task.delegate = TaskFollower()
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        challenged.mutate { $0 += 1 }
        return (.useCredential, challenge.protectionSpace.serverTrust.map(URLCredential.init(trust:)))
    }
}

/// A caller's delegate can't re-enable redirects or take over trust decisions.
@Suite(.serialized) struct RedirectDelegateAllowlistTests {
    @Test func aDelegateThatHandsEachTaskAFollowerStillCannotFollow() async throws {
        HopProtocol.requested.mutate { $0 = [] }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HopProtocol.self]
        let client = URLSessionHTTPClient(configuration: configuration, delegate: SneakyDelegate())

        let response = try await client.send(HTTPRequest(url: try #require(URL(string: "https://hop.test/start")),
                                                         timeout: 5))

        #expect(response.status == 302)
        #expect(HopProtocol.requested.value == ["/start"])
    }

    @Test func onlyReadOnlyCallsReachTheCallersDelegate() {
        let refusal = RedirectRefusal(forwardingTo: SneakyDelegate())
        #expect(!refusal.responds(to: #selector(URLSessionTaskDelegate.urlSession(_:didCreateTask:))))
        #expect(!refusal.responds(to: #selector(URLSessionDelegate.urlSession(_:didReceive:completionHandler:))))
        #expect(refusal.forwardingTarget(for: #selector(URLSessionTaskDelegate.urlSession(_:didCreateTask:))) == nil)
    }
}

/// Writes a feed file keyed on `keyPath` that names `configDir`, with a 5-hour figure and `writtenAt`.
private func writeFeed(_ home: TempHome, keyPath: String, configDir: String, five: Double, writtenAt: Date) throws {
    let file = StatusLineFeed.feedFile(configDirPath: keyPath, root: home.root)
    let object: [String: Any] = ["version": 1, "configDir": configDir, "writtenAt": writtenAt.timeIntervalSince1970,
                                 "rate_limits": ["five_hour": ["used_percentage": five]]]
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: object).write(to: file)
}

/// Every candidate feed file is read, and the newest valid one wins.
@Suite struct FeedCandidateTests {
    private let composedName = "Caf\u{00E9}"
    private let decomposedName = "Cafe\u{0301}"

    private func target(_ home: TempHome, _ name: String) -> UsageTarget {
        UsageTarget(accountId: "acc-1", configDir: URL(fileURLWithPath: home.url.path + "/" + name + "/home"),
                    pollInterval: 300)
    }

    @Test func theNewestOfTwoLiveFeedsWins() async throws {
        let home = try TempHome()
        let composed = home.url.path + "/" + composedName + "/home"
        let decomposed = home.url.path + "/" + decomposedName + "/home"
        try writeFeed(home, keyPath: decomposed, configDir: decomposed, five: 10,
                      writtenAt: usageEpoch.addingTimeInterval(-600))
        try writeFeed(home, keyPath: composed, configDir: composed, five: 55, writtenAt: usageEpoch)
        let reader = StatusLineUsageProvider(root: home.root, clock: FakeClock(usageEpoch))

        let snapshot = try #require(await reader.read(target(home, decomposedName)))

        #expect(snapshot.fiveHourPct == 55)
        #expect(snapshot.fetchedAt == usageEpoch)
    }

    @Test func aCandidateForAnotherFolderDoesNotHideTheNextOne() async throws {
        let home = try TempHome()
        let composed = home.url.path + "/" + composedName + "/home"
        let decomposed = home.url.path + "/" + decomposedName + "/home"
        try writeFeed(home, keyPath: decomposed, configDir: "/somewhere/else", five: 10, writtenAt: usageEpoch)
        try writeFeed(home, keyPath: composed, configDir: composed, five: 55, writtenAt: usageEpoch)
        let reader = StatusLineUsageProvider(root: home.root, clock: FakeClock(usageEpoch))

        #expect(await reader.read(target(home, decomposedName))?.fiveHourPct == 55)
    }

    @Test func anUnreadableCandidateDoesNotHideAValidOne() async throws {
        let home = try TempHome()
        let composed = home.url.path + "/" + composedName + "/home"
        let decomposed = home.url.path + "/" + decomposedName + "/home"
        let pipe = StatusLineFeed.feedFile(configDirPath: decomposed, root: home.root)
        try FileManager.default.createDirectory(at: pipe.deletingLastPathComponent(), withIntermediateDirectories: true)
        #expect(mkfifo(pipe.path, 0o600) == 0)
        try writeFeed(home, keyPath: composed, configDir: composed, five: 55, writtenAt: usageEpoch)
        let reader = StatusLineUsageProvider(root: home.root, clock: FakeClock(usageEpoch))

        let snapshot = try #require(await reader.read(target(home, decomposedName)))

        #expect(snapshot.status == .fresh)
        #expect(snapshot.fiveHourPct == 55)
    }

    @Test func aConfigDirMixingUnicodeFormsIsFoundThroughItsStoredText() async throws {
        let home = try TempHome()
        try StatusLineFeedIntegration(root: home.root, clock: FakeClock()).install()
        let mixed = home.url.path + "/" + composedName + "/" + decomposedName + "/home"
        let wrapper = home.root.switchboardDir.appendingPathComponent("bin/switchboard-statusline").path
        let payload = #"{"rate_limits": {"five_hour": {"used_percentage": 42}}}"#
        // Process hands environment values over decomposed, so the mixed bytes are made by sh itself.
        _ = try await home.runPiped(
            #"CLAUDE_CONFIG_DIR="$(printf '%s/Caf\303\251/Cafe\314\201/home' "$HOME")" "# + shQuoted(wrapper),
            input: payload)
        let reader = StatusLineUsageProvider(root: home.root, clock: FakeClock(Date()))
        let target = UsageTarget(accountId: "acc-1", configDir: URL(fileURLWithPath: mixed), pollInterval: 300,
                                 configDirPath: mixed)

        #expect(await reader.read(target)?.fiveHourPct == 42)
    }
}

/// Holds `orca account list` until opened, so a test can act while a read is in flight.
private final class GatedListRunner: ProcessRunner, @unchecked Sendable {
    private let inner = TerminatingProcessRunner()
    let entered = LockedBox(false)
    let open = LockedBox(false)

    func run(_ executable: URL, arguments: [String], environment: [String: String]?) async throws -> ProcessResult {
        if arguments.starts(with: ["account", "list"]) {
            entered.mutate { $0 = true }
            while !open.value { try await Task.sleep(for: .milliseconds(10)) }
        }
        return try await inner.run(executable, arguments: arguments, environment: environment)
    }
}

/// A claim waits until a sync already running has finished.
@Suite struct OrcaSyncClaimDrainTests {
    @Test func aClaimWaitsForADirectSyncInFlight() async throws {
        let harness = try ProviderHarness(orcaRunning: true)
        try await harness.listOrcaAccounts(selecting: nil)
        try harness.orca?.answer("account-list", harness.orcaListData(selecting: ProviderHarness.idA))
        let runner = GatedListRunner()
        let backend = OrcaBackend(cli: OrcaCLI(executable: try #require(harness.orca).executable, runner: runner))
        let sync = harness.sync
        let direct = Task { try await sync.sync(using: backend) }
        while !runner.entered.value { try await Task.sleep(for: .milliseconds(10)) }

        let claimed = LockedBox(false)
        let claim = Task {
            let won = await sync.claim(OrcaSyncOwner())
            claimed.mutate { $0 = true }
            return won
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(!claimed.value, "the claim returned while a sync was still applying")

        runner.open.mutate { $0 = true }
        _ = try await direct.value
        #expect(await claim.value)
        #expect(try await harness.vault.activeState(.code)?.accountId == harness.accountId(orcaId: ProviderHarness.idA))
    }
}

/// The adoption transaction never writes stale hidden rows and rolls back whole.
@Suite struct AdoptTransactionRaceTests {
    private struct Rows {
        let hidden: Account
        let account: Account
        let profile: CodeProfile
    }

    private func rows(_ vault: Vault) async throws -> Rows {
        var hidden = usageAccount("hidden")
        hidden.owner = .orca
        hidden.accountUuid = "u-a"
        hidden.removedInOrca = true
        try await vault.save(hidden)
        var account = usageAccount("acct-native")
        account.accountUuid = "u-a"
        let profile = CodeProfile(accountId: "acct-native", configDir: "/profiles/acct-native/home", sharedLinks: [],
                                  shareHistory: false, status: .ready, lastVerifiedAt: usageEpoch)
        return Rows(hidden: hidden, account: account, profile: profile)
    }

    @Test func anAccountRestoredSinceItWasReadIsNotHiddenAgain() async throws {
        let vault = try Vault.inMemory()
        let rows = try await rows(vault)
        let (stale, account, profile) = (rows.hidden, rows.account, rows.profile)
        var restored = stale
        restored.removedInOrca = false
        restored.email = "restored@example.com"
        try await vault.save(restored)

        await #expect(throws: VaultError.duplicateAccount) {
            try await vault.adopt(account, profile: profile, releasing: [stale])
        }

        let after = try #require(try await vault.account(id: "hidden"))
        #expect(!after.removedInOrca)
        #expect(after.accountUuid == "u-a")
        #expect(after.email == "restored@example.com")
        #expect(try await vault.account(id: "acct-native") == nil)
    }

    @Test func aWriteRefusedInsideTheTransactionRollsTheReleaseBack() async throws {
        let vault = try Vault.inMemory()
        let rows = try await rows(vault)
        let (hidden, account, profile) = (rows.hidden, rows.account, rows.profile)
        try await vault.save(usageAccount("other"))
        try await vault.save(CodeProfile(accountId: "other", configDir: profile.configDir, sharedLinks: [],
                                         shareHistory: false, status: .ready, lastVerifiedAt: usageEpoch))

        await #expect(throws: VaultError.invalidRecord) {
            try await vault.adopt(account, profile: profile, releasing: [hidden])
        }

        #expect(try await vault.account(id: "hidden")?.accountUuid == "u-a")
        #expect(try await vault.account(id: "acct-native") == nil)
    }
}
