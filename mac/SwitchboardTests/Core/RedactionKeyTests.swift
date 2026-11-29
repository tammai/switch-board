import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct RedactionKeyTests {
    @Test(arguments: [
        "ANTHROPIC_AUTH_TOKEN=s3cr3tvalue",
        "export CLAUDE_CODE_OAUTH_TOKEN=s3cr3tvalue",
        "GITHUB_TOKEN: s3cr3tvalue",
        "{\"env\":{\"ANTHROPIC_API_KEY\":\"s3cr3tvalue\"}}",
        "x-api-key: s3cr3tvalue",
        "{\"oauthAccessToken\":\"s3cr3tvalue\"}",
        "{\"token\": \"s3cr3tvalue\"}",
        "sessionKey=s3cr3tvalue",
        "{'refreshToken': 's3cr3tvalue'}",
        "{\\\"accessToken\\\":\\\"s3cr3tvalue\\\"}",
        "Authorization: Basic s3cr3tvalue",
        "Proxy-Authorization: Digest username=\"x\", s3cr3tvalue",
        "\"Authorization\": \"Token s3cr3tvalue\"",
        "https://example.invalid/cb?code=1&access_token=s3cr3tvalue&x=1",
        "{\"password\": \"ab\\\"s3cr3tvalue\"}",
        "{\"password\": \"s3cr3tvalue\\\"more\"}",
        "{'password': 'it\\'s s3cr3tvalue'}",
        "{\\\"password\\\":\\\"a\\\\\\\"s3cr3tvalue\\\"}",
        "\"Authorization\": \"Basic a\\\"s3cr3tvalue\"",
        "%22accessToken%22%3A%22s3cr3tvalue%22",
        "q=%22accesstoken%22%3a%22s3cr3tvalue%22&x=1",
        "{\"password\": \"unterminated s3cr3tvalue",
        "AWS_SECRET_ACCESS_KEY=s3cr3tvalue",
        "secret_key: s3cr3tvalue",
        "passphrase=s3cr3tvalue",
        "orca --token s3cr3tvalue --json",
        "orca --api-key=s3cr3tvalue",
        "{ \"token\" => \"s3cr3tvalue\" }"
    ])
    func secretValuesUnderAnyKeySpellingAreRedacted(line: String) {
        let redacted = Redaction.redact(line)
        #expect(!redacted.contains("s3cr3tvalue"), "\(redacted)")
        #expect(redacted.contains(Redaction.placeholder))
    }

    @Test(arguments: [
        "{\"max_tokens\": 1024, \"input_tokens\": 12}",
        "tokens used: 512",
        "token expired, run Claude once to refresh",
        "Claude Code-credentials-1a2b3c4d not found",
        "PWD=/Users/someone/dev/project"
    ])
    func wordsThatOnlyMentionTokensStayReadable(line: String) {
        #expect(Redaction.redact(line) == line)
    }

    @Test(arguments: [
        "ANTHROPIC_AUTH_TOKEN=s3cr3tvalue",
        "Authorization: Bearer abc.def",
        "Authorization: Basic s3cr3tvalue",
        "{\"accessToken\":\"x\"}",
        "{\"password\": \"ab\\\"cd\"}",
        "%22accessToken%22%3A%22v%22",
        "orca --token abc",
        "{\"password\": \"unterminated",
        String(repeating: "Z9q2Lm7K", count: 6)
    ])
    func redactionIsIdempotent(line: String) {
        let once = Redaction.redact(line)
        #expect(Redaction.redact(once) == once)
        #expect(!Redaction.containsSecret(once))
    }

    @Test func aLongUnbrokenRunIsRedactedQuickly() {
        let run = String(repeating: "a", count: 200_000)
        let start = Date()
        _ = Redaction.redact(run + " " + run.replacingOccurrences(of: "a", with: "a1"))
        #expect(Date().timeIntervalSince(start) < 2)
    }
}
