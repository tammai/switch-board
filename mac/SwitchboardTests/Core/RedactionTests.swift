import Foundation
import Testing
@testable import SwitchboardShared

private let oauthToken = ["sk", "ant", "oat01", String(repeating: "Ab3x", count: 12)].joined(separator: "-")
private let opaqueToken = String(repeating: "Z9q2Lm7K", count: 6)
private let jwt = ["eyJhbGciOiJIUzI1NiJ9", "eyJzdWIiOiIxMjM0NTY3ODkwIn0", "dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U"]
    .joined(separator: ".")

@Suite struct RedactionTests {
    @Test(arguments: [
        "refresh failed for \(oauthToken) today",
        "Authorization: Bearer \(opaqueToken)",
        "authorization: bearer short-but-secret",
        "jwt \(jwt) seen",
        "{\"accessToken\":\"abc123\",\"label\":\"Work\"}",
        "{\"refresh_token\": \"def456\"}",
        "authToken=ghi789&x=1",
        "orca runtime token \(opaqueToken)",
        "password: hunter2"
    ])
    func tokenLikeStringsAreRedacted(line: String) {
        let redacted = Redaction.redact(line)
        #expect(redacted.contains("<redacted>"), "\(redacted)")
        for secret in [oauthToken, opaqueToken, jwt, "abc123", "def456", "ghi789", "short-but-secret", "hunter2"] {
            #expect(!redacted.contains(secret), "\(redacted)")
        }
        #expect(Redaction.containsSecret(line))
    }

    @Test(arguments: [
        "/Users/someone/Library/Application Support/Switchboard/claude-profiles/"
            + "3F2504E0-4F89-11D3-9A0C-0305E82C3301/home",
        "account 3F2504E0-4F89-11D3-9A0C-0305E82C3301 switched",
        "signed in as first.last+work@example.com",
        "Claude Code-credentials-1a2b3c4d",
        "{\"label\":\"Work\",\"plan\":\"max_20x\"}"
    ])
    func pathsUUIDsAndEmailsStayReadable(line: String) {
        #expect(Redaction.redact(line) == line)
        #expect(!Redaction.containsSecret(line))
    }

    @Test func loggerHandsOnlyRedactedTextToItsSink() {
        let received = LockedBox<[String]>([])
        let log = AppLog(category: "test") { _, text in received.mutate { $0.append(text) } }
        log.info("token \(oauthToken)")
        log.error("Bearer \(opaqueToken) rejected")
        #expect(received.value.count == 2)
        for text in received.value {
            #expect(!text.contains(oauthToken) && !text.contains(opaqueToken))
            #expect(text.contains("<redacted>"))
        }
    }

    @Test func secretValuePrintsRedacted() {
        let secret = SecretValue(Data(oauthToken.utf8))
        #expect("\(secret)" == "<redacted>")
        #expect(String(describing: secret) == "<redacted>")
        #expect(String(reflecting: secret) == "<redacted>")
        #expect(secret.withData { String(bytes: $0, encoding: .utf8) } == oauthToken)
    }
}
