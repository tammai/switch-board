import Foundation
@testable import SwitchboardShared

/// `contract/fixtures/usage/`, read in place (the test bundle carries no copies).
let usageFixtures = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // Usage
    .deletingLastPathComponent() // SwitchboardTests
    .deletingLastPathComponent() // mac
    .deletingLastPathComponent() // repo
    .appendingPathComponent("contract/fixtures/usage", isDirectory: true)

/// The bytes of a usage fixture.
func usageFixture(_ name: String) throws -> Data {
    try Data(contentsOf: usageFixtures.appendingPathComponent(name))
}

/// 2025-11-29T11:00:00Z, the fixtures' 5-hour reset.
let fiveHourReset = Date(timeIntervalSince1970: 1_764_414_000)
/// 2025-12-03T09:00:00Z, the fixtures' 7-day reset.
let sevenDayReset = Date(timeIntervalSince1970: 1_764_752_400)
/// The fake clock's start, also the feed fixture's `writtenAt`.
let usageEpoch = Date(timeIntervalSince1970: 1_764_400_000)

/// A token-shaped fake, assembled at run time so no token-like literal sits in the source.
func fakeAccessToken() -> String {
    "sk-ant-" + "oat01-" + String(repeating: "Q7xZ", count: 16)
}

/// A JSON object from text.
func usageJSONObject(_ text: String) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
}

/// An account row for the Vault (usage rows reference it).
func usageAccount(_ id: String) -> Account {
    Account(id: id, label: "Label \(id)", color: "#F97316", email: nil, accountUuid: nil, orgUuid: nil,
            orgName: nil, plan: "pro", owner: .switchboard, orcaAccountId: nil, removedInOrca: false,
            createdAt: usageEpoch, updatedAt: usageEpoch, orcaSyncedAt: nil)
}

/// A reading with the given figures.
func reading(_ accountId: String, source: UsageSource = .statusline, five: Double? = nil, seven: Double? = nil,
             status: UsageStatus = .fresh, fetchedAt: Date = usageEpoch) -> UsageSnapshot {
    UsageSnapshot(id: nil, accountId: accountId, source: source, fiveHourPct: five, sevenDayPct: seven,
                  scopedWeekly: nil, extraUsage: nil, fiveHourResetsAt: nil, sevenDayResetsAt: nil,
                  fetchedAt: fetchedAt, status: status, raw: nil)
}

/// A provider that answers with a scripted reading and records that it was asked.
final class StubUsageProvider: UsageProvider, @unchecked Sendable {
    let source: UsageSource
    private let answer: LockedBox<UsageSnapshot?>
    private let log: LockedBox<[UsageSource]>

    init(_ source: UsageSource, _ answer: UsageSnapshot?, log: LockedBox<[UsageSource]> = LockedBox([])) {
        self.source = source
        self.answer = LockedBox(answer)
        self.log = log
    }

    /// Changes the scripted reading.
    func set(_ snapshot: UsageSnapshot?) { answer.mutate { $0 = snapshot } }

    func read(_ target: UsageTarget) async -> UsageSnapshot? {
        log.mutate { $0.append(source) }
        return answer.value
    }
}

/// A token provider with one scripted token.
final class FakeUsageTokens: UsageTokenProvider, @unchecked Sendable {
    private let stored: LockedBox<UsageToken?>

    init(_ token: UsageToken?) { stored = LockedBox(token) }

    func token(for target: UsageTarget) async -> UsageToken? { stored.value }
}

/// Records the request in `recordingInto`, then fails like a dropped connection.
struct FailingHTTPClient: HTTPClient {
    let recordingInto: FakeHTTPClient

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        _ = try? await recordingInto.send(HTTPRequest(url: URL(string: "https://unscripted.invalid")!))
        throw URLError(.networkConnectionLost)
    }
}

/// A poller wired to fakes, with the proxies it built clients for and the log lines it wrote.
struct PollerRig {
    let home: TempHome
    let clock = FakeClock(usageEpoch)
    let http = FakeHTTPClient()
    let proxies = LockedBox<[URL?]>([])
    let logs = LockedBox<[String]>([])
    /// When set, every request fails as if the network were down.
    let transportFails = LockedBox(false)
    let poller: UsageEndpointPoller
    let target: UsageTarget

    /// A rig whose token expires 30 days after the clock's start (longer than any test runs) unless told otherwise.
    init(token: UsageToken? = UsageToken(accessToken: SecretValue(Data(fakeAccessToken().utf8)),
                                         expiresAt: usageEpoch.addingTimeInterval(30 * 86_400)),
         interval: TimeInterval = 300) throws {
        home = try TempHome()
        let configDir = home.url.appendingPathComponent("profile/home", isDirectory: true)
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        target = UsageTarget(accountId: "acc-1", configDir: configDir, pollInterval: interval)
        let http = self.http
        let proxies = self.proxies
        let logs = self.logs
        let transportFails = self.transportFails
        poller = UsageEndpointPoller(
            tokens: FakeUsageTokens(token), clock: clock,
            log: AppLog(category: "test") { _, line in logs.mutate { $0.append(line) } },
            makeClient: { proxy in
                proxies.mutate { $0.append(proxy) }
                return transportFails.value ? FailingHTTPClient(recordingInto: http) : http
            })
    }

    /// Scripts the endpoint's answer.
    func respond(_ status: Int, body: Data = Data(), headers: [String: String] = [:]) {
        http.respond(to: UsageEndpointPoller.endpoint, with: HTTPResponse(status: status, headers: headers, body: body))
    }

    /// Requests sent so far.
    var requestCount: Int { http.recordedRequests.count }
}
