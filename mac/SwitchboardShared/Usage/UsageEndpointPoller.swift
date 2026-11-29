import Foundation

/// Polls the usage endpoint, the fallback source: at most once per poll interval per account, never before a 429's
/// wait has passed, only with an unexpired token (contract U3). [verify S3]
actor UsageEndpointPoller: UsageProvider {
    static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    /// The Claude Code version the request names, as Orca sends it.
    static let claudeCodeVersion = "2.1.0"

    /// Waits after successive 429s without `Retry-After`, in minutes; the last repeats.
    private static let backoffMinutes: [Double] = [1, 2, 4, 8, 16, 30]

    private struct AccountState {
        var lastReading: UsageSnapshot?
        var lastAttempt: Date?
        var lastGood: UsageSnapshot?
        var retryAt: Date?
        var consecutive429 = 0
    }

    private let tokens: any UsageTokenProvider
    private let clock: any WallClock
    private let log: AppLog
    private let makeClient: @Sendable (URL?) -> any HTTPClient
    private var states: [String: AccountState] = [:]
    private var clients: [URL?: any HTTPClient] = [:]

    /// A poller; `makeClient` builds the client for a proxy URL (nil: direct).
    init(tokens: any UsageTokenProvider, clock: any WallClock, log: AppLog = AppLog(category: "usage"),
         makeClient: @escaping @Sendable (URL?) -> any HTTPClient = { ProxyHTTPClient.client(proxy: $0) }) {
        self.tokens = tokens
        self.clock = clock
        self.log = log
        self.makeClient = makeClient
    }

    nonisolated var source: UsageSource { .endpoint }

    func read(_ target: UsageTarget) async -> UsageSnapshot? {
        guard let configDir = target.configDir else { return nil }
        let now = clock.now()
        if let held = heldReading(target, now: now) { return held }
        guard let token = await tokens.token(for: target), let expiresAt = token.expiresAt, expiresAt > now,
              let bearer = Self.headerValue(token) else {
            return .unknown(accountId: target.accountId, source: .endpoint, fetchedAt: now)
        }
        // Another read may have started a request while the token was being read.
        if let held = heldReading(target, now: now) { return held }
        var state = states[target.accountId] ?? AccountState()
        state.lastAttempt = now
        state.retryAt = nil
        states[target.accountId] = state
        let reading = await fetch(target, bearer: bearer, client: client(for: configDir), now: now, state: &state)
        state.lastReading = reading
        states[target.accountId] = state
        return reading
    }

    /// The token as header text: printable ASCII only, so a damaged credential sends nothing rather than garbage.
    private static func headerValue(_ token: UsageToken) -> String? {
        token.accessToken.withData { data -> String? in
            guard !data.isEmpty, data.allSatisfy({ (0x21...0x7E).contains($0) }) else { return nil }
            return String(data: data, encoding: .ascii)
        }
    }

    /// One client per proxy, kept for the poller's life, so polling doesn't pile up URL sessions.
    private func client(for configDir: URL) -> any HTTPClient {
        let proxy = ClaudeProxySetting.proxyURL(configDir: configDir)
        if let client = clients[proxy] { return client }
        let client = makeClient(proxy)
        clients[proxy] = client
        return client
    }

    /// The reading to give without a request: inside a 429's wait, or within the poll interval of the last try.
    private func heldReading(_ target: UsageTarget, now: Date) -> UsageSnapshot? {
        guard let state = states[target.accountId] else { return nil }
        if let retryAt = state.retryAt, now < retryAt { return rateLimited(target, state, now: now) }
        if let attempt = state.lastAttempt, now.timeIntervalSince(attempt) < target.pollInterval {
            return state.lastReading ?? .unknown(accountId: target.accountId, source: .endpoint, fetchedAt: now)
        }
        return nil
    }

    private func fetch(_ target: UsageTarget, bearer: String, client: any HTTPClient, now: Date,
                       state: inout AccountState) async -> UsageSnapshot {
        let request = HTTPRequest(url: Self.endpoint, headers: [
            "Authorization": "Bearer " + bearer,
            "anthropic-beta": "oauth-2025-04-20",
            "User-Agent": "claude-code/\(Self.claudeCodeVersion)"
        ])
        let response: HTTPResponse
        do {
            response = try await client.send(request)
        } catch {
            log.error("usage endpoint unreachable for \(target.accountId): \(type(of: error))")
            return .unknown(accountId: target.accountId, source: .endpoint, fetchedAt: now)
        }

        switch response.status {
        case 200:
            state.consecutive429 = 0
            let reading = EndpointUsageParser.snapshot(body: response.body, accountId: target.accountId, fetchedAt: now)
            if reading.status == .fresh {
                state.lastGood = reading
            } else {
                log.error("usage endpoint answered an unknown shape for \(target.accountId)")
            }
            return reading
        case 429:
            let wait = Self.retryAfter(response.headers, now: now)
                ?? Self.backoffMinutes[min(state.consecutive429, Self.backoffMinutes.count - 1)] * 60
            state.consecutive429 += 1
            state.retryAt = now.addingTimeInterval(wait)
            log.info("usage endpoint rate-limited \(target.accountId); next try in \(Int(wait)) s")
            return rateLimited(target, state, now: now)
        case 401:
            log.error("usage endpoint refused the token of \(target.accountId) (401)")
            return .unknown(accountId: target.accountId, source: .endpoint, fetchedAt: now, status: .authError)
        default:
            log.error("usage endpoint answered \(response.status) for \(target.accountId)")
            return .unknown(accountId: target.accountId, source: .endpoint, fetchedAt: now)
        }
    }

    /// The last good figures, with their own age, marked rate-limited; no figures when there were none.
    private func rateLimited(_ target: UsageTarget, _ state: AccountState, now: Date) -> UsageSnapshot {
        guard var reading = state.lastGood else {
            return .unknown(accountId: target.accountId, source: .endpoint, fetchedAt: now, status: .rateLimited)
        }
        reading.status = .rateLimited
        return reading
    }

    /// The longest `Retry-After` honoured; a larger one would stop usage for good until a restart.
    private static let maxRetryAfter: TimeInterval = 86_400

    /// `Retry-After` as delay seconds or an HTTP date, at most a day; nil when absent or unreadable.
    private static func retryAfter(_ headers: [String: String], now: Date) -> TimeInterval? {
        guard let value = headers.first(where: { $0.key.caseInsensitiveCompare("Retry-After") == .orderedSame })?
            .value.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        let seconds: TimeInterval
        if value.allSatisfy({ $0.isASCII && $0.isNumber }) {
            seconds = Double(value) ?? .infinity
        } else {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "GMT")
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            guard let date = formatter.date(from: value) else { return nil }
            seconds = max(0, date.timeIntervalSince(now))
        }
        return min(seconds, maxRetryAfter)
    }
}
