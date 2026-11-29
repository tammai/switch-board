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
