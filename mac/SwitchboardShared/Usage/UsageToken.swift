import Foundation

/// The OAuth access token the usage endpoint needs, with its expiry; prints as `<redacted>`.
struct UsageToken: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    let accessToken: SecretValue
    let expiresAt: Date?

    /// The token in Claude Code's credentials JSON (`claudeAiOauth.accessToken`, `expiresAt` in ms).
    static func claudeCredentials(_ secret: SecretValue) -> UsageToken? {
        secret.withData { data -> UsageToken? in
            guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let oauth = object["claudeAiOauth"] as? [String: Any],
                  let token = oauth["accessToken"] as? String, !token.isEmpty else { return nil }
            return UsageToken(accessToken: SecretValue(Data(token.utf8)),
                              expiresAt: UsageFields.date(oauth["expiresAt"]))
        }
    }

    var description: String { Redaction.placeholder }
    var debugDescription: String { Redaction.placeholder }
}

/// Gives the current token of an account's config dir, or nil; never refreshes or stores it.
protocol UsageTokenProvider: Sendable {
    func token(for target: UsageTarget) async -> UsageToken?
}

/// The endpoint's token from Claude Code's own Keychain item, read only (contract U4.1, P4.4) [verify S1/S3]: the
/// default item for System default, else the profile's item through every path alias, never the default item.
struct KeychainUsageTokenProvider: UsageTokenProvider {
    let keychain: any KeychainClient
    /// The home folder the `~/…` and `$HOME/…` aliases are spelled against.
    let home: URL
    /// The environment `$USER` is read from.
    let environment: [String: String]
    let log: AppLog
    /// With a clock, a read that found no token is remembered for the target's poll interval (contract U4.1).
    let clock: (any WallClock)?
    private let noToken = NoTokenMemo()

    init(keychain: any KeychainClient, home: URL, environment: [String: String],
         log: AppLog = AppLog(category: "usage"), clock: (any WallClock)? = nil) {
        self.keychain = keychain
        self.home = home
        self.environment = environment
        self.log = log
        self.clock = clock
    }

    func token(for target: UsageTarget) async -> UsageToken? {
        let key = target.accountId + "\u{0}" + (target.configDir?.path ?? "")
        if let clock, noToken.holds(key, now: clock.now()) { return nil }
        let token = await read(target)
        if let clock, token == nil {
            noToken.remember(key, until: clock.now().addingTimeInterval(target.pollInterval))
        }
        return token
    }

    private func read(_ target: UsageTarget) async -> UsageToken? {
        do {
            let secret: SecretValue?
            if target.accountId == Account.systemId {
                secret = try await keychain.readGenericPassword(
                    service: ClaudeKeychainNaming.defaultService,
                    account: ClaudeKeychainNaming.accountName(environment: environment))
            } else if let configDir = target.configDir {
                let lookup = ProfileCredentialLookup(keychain: keychain, home: home, environment: environment)
                secret = try await lookup.find(configDir: configDir)?.secret
            } else {
                secret = nil
            }
            return secret.flatMap(UsageToken.claudeCredentials)
        } catch {
            log.error("usage token of \(target.accountId) not read: \(error)")
            return nil
        }
    }
}

/// Keys whose last Keychain read found no token, each until a time; holds no secret.
private final class NoTokenMemo: @unchecked Sendable {
    private let lock = NSLock()
    private var until: [String: Date] = [:]

    func holds(_ key: String, now: Date) -> Bool {
        lock.withLock { until[key].map { now < $0 } ?? false }
    }

    func remember(_ key: String, until date: Date) {
        lock.withLock { until[key] = date }
    }
}
