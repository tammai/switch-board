import Foundation
import Testing
@testable import SwitchboardShared

// Every way a secret value is quoted or encoded, crossed with value shapes that contain quotes and escapes.
// A new form is one row in `forms`; a new shape is one entry in `shapes`.

private struct Form: Sendable, CustomStringConvertible {
    let description: String
    /// The line as it would be logged, with `value` written the way this form writes it.
    let render: @Sendable (String) -> String
}

private func jsonEscaped(_ value: String) -> String {
    value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
}

private func percentEncoded(_ text: String) -> String {
    text.unicodeScalars.map { scalar in
        CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII
            ? String(scalar) : String(format: "%%%02X", scalar.value)
    }.joined()
}

private func shellDouble(_ value: String) -> String {
    var out = ""
    for character in value {
        if "\"\\$`".contains(character) { out.append("\\") }
        out.append(character)
    }
    return out
}

private func json(_ value: String) -> String { "{\"password\": \"\(jsonEscaped(value))\", \"label\": \"Work\"}" }

private let forms: [Form] = [
    Form(description: "JSON") { json($0) },
    Form(description: "JSON truncated") { "{\"password\": \"\(jsonEscaped($0))" },
    Form(description: "escaped JSON") { "{\"raw\": \"\(jsonEscaped(json($0)))\"}" },
    Form(description: "escaped JSON truncated") { "{\"raw\": \"{\\\"password\\\":\\\"\(jsonEscaped(jsonEscaped($0)))" },
    Form(description: "env JSON key") { "{\"env\":{\"ANTHROPIC_AUTH_TOKEN\":\"\(jsonEscaped($0))\"}}" },
    Form(description: "shell double") { "export API_TOKEN=\"\(shellDouble($0))\" && run" },
    Form(description: "shell double truncated") { "export API_TOKEN=\"\(shellDouble($0))" },
    Form(description: "shell single") {
        "export API_TOKEN='\($0.replacingOccurrences(of: "'", with: "'\\''"))' && run"
    },
    Form(description: "shell bare") { "API_TOKEN=\($0.replacingOccurrences(of: " ", with: "\\ ")) run" },
    Form(description: "YAML single") { "password: '\($0.replacingOccurrences(of: "'", with: "''"))'\nnext: 1" },
    Form(description: "YAML double") { "password: \"\(jsonEscaped($0))\"\nnext: 1" },
    Form(description: "YAML plain") { "password: \($0)\nnext: 1" },
    Form(description: "percent-encoded JSON") { percentEncoded(json($0)) },
    Form(description: "percent-encoded JSON truncated") { percentEncoded("{\"password\": \"\(jsonEscaped($0))") },
    Form(description: "query") { "https://example.invalid/cb?access_token=\(percentEncoded($0))&x=1" },
    Form(description: "header") { "Authorization: Basic \($0)" },
    Form(description: "JSON header") { "{\"Authorization\": \"Token \(jsonEscaped($0))\", \"x\": 1}" },
    Form(description: "flag") { "orca --token '\($0.replacingOccurrences(of: "'", with: "'\\''"))' --json" },
    Form(description: "flag equals") { "orca --api-key=\"\(shellDouble($0))\" --json" },
    Form(description: "arrow") { "{ \"token\" => \"\(jsonEscaped($0))\" }" }
]

// Every input a security review named, with the secret piece that must not survive. A new finding is one row.
private let reviewerInputs: [(line: String, secret: String)] = [
    ("ANTHROPIC_AUTH_TOKEN=k9v8u7t6s5", "k9v8u7t6s5"),
    ("export CLAUDE_CODE_OAUTH_TOKEN=k9v8u7t6s5", "k9v8u7t6s5"),
    ("x-api-key: k9v8u7t6s5", "k9v8u7t6s5"),
    ("{\"oauthToken\":\"k9v8u7t6s5\"}", "k9v8u7t6s5"),
    ("sessionKey=k9v8u7t6s5", "k9v8u7t6s5"),
    ("{\"token\": \"k9v8u7t6s5\"}", "k9v8u7t6s5"),
    ("{'refreshToken': 'k9v8u7t6s5'}", "k9v8u7t6s5"),
    ("{\\\"accessToken\\\":\\\"k9v8u7t6s5\\\"}", "k9v8u7t6s5"),
    ("Authorization: Basic k9v8u7t6s5", "k9v8u7t6s5"),
    ("{\"password\": \"ab\\\"k9v8u7t6s5\"}", "k9v8u7t6s5"),
    ("%22accessToken%22%3A%22k9v8u7t6s5%22", "k9v8u7t6s5"),
    ("{\\\"password\\\":\\\"ab\\\\\\\"k9v8u7t6s5", "k9v8u7t6s5"),
    ("%22password%22%3A%22ab%5C%22k9v8u7t6s5%22", "k9v8u7t6s5"),
    ("TOKEN='ab'\\''k9v8u7t6s5'", "k9v8u7t6s5"),
    ("TOKEN=\"ab\"k9v8u7t6s5", "k9v8u7t6s5"),
    ("password: 'ab''k9v8u7t6s5'", "k9v8u7t6s5"),
    (String(repeating: "a1", count: 40) + ".token=k9v8u7t6s5", "k9v8u7t6s5"),
    ("orca --password ab,cdefghijkl\"x", "cdefghijkl"),
    ("%22password%22%3A%22abc%5C%22%20defghijkl%22", "defghijkl"),
    ("password: Tr0ub4dor&3xyzabcdefg", "3xyzabcdefg"),
    ("orca --token ab\\ k9v8u7t6s5 --json", "k9v8u7t6s5"),
    ("authorization: bearer k9v8u7t6s5", "k9v8u7t6s5"),
    ("Bearer k9v8u7t6s5", "k9v8u7t6s5"),
    ("{\"password=hunter2pw\":1}", "hunter2pw"),
    ("{\"https://h.invalid/cb?access_token=abc123def\":{\"a\":1},\"n\":1}", "abc123def"),
    ("{\"token=\":\"secretval\"}", "secretval"),
    ("{\"raw\":\"{\\\"token\\\":\\\"k9v8u7t6s5\\\"}\"}", "k9v8u7t6s5"),
    ("{\"raw\":\"{\\\"inner\\\":\\\"{\\\\\\\"token\\\\\\\":\\\\\\\"k9v8u7t6s5\\\\\\\"}\\\"}\"}", "k9v8u7t6s5"),
    ("{\"error\":\"failed\\nABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789abc\",\"token\":\"k9v8u7t6s5\"}", "k9v8u7t6s5"),
    ("%7B%5C%22token%5C%22%3A%5C%22hunter2pw%5C%22%7D", "hunter2pw"),
    ("{&quot;token&quot;:&quot;hunter2pw&quot;}", "hunter2pw"),
    ("{\\u0022token\\u0022:\\u0022hunter2pw\\u0022}", "hunter2pw")
]

private let shapes = [
    "s3cr3tAAAA9",
    "s3cr\"3tBBBB9",
    "s3cr'3tCCCC9",
    "s3cr\\3tDDDD9",
    "s3cr\\\"3tEEEE9",
    "s3cr 3tFFFF9",
    "s3cr''3tGGGG9",
    "s3cr%223tHHHH9",
    "s3cr\\\" 3tJJJJ9",
    "s3cr,3tKKKK\"9",
    "s3cr&3tLLLL9"
]

private let adversarialLines: [String] = {
    var lines: [String] = []
    lines.append("{\"password\": \"" + String(repeating: "\\", count: 100_000) + "x")
    lines.append("{\\\"password\\\":\\\"" + String(repeating: "\\", count: 100_000) + "x")
    lines.append("{\\\"password\\\":\\\"" + String(repeating: "\\\\\\\"", count: 25_000) + "x")
    lines.append("{\"password\": \"" + String(repeating: "\\\"", count: 50_000))
    lines.append("%22token%22%3A%22" + String(repeating: "%5C%22", count: 16_000))
    lines.append(String(repeating: "token: '\n", count: 10_000))
    lines.append(String(repeating: "token=\"a\"", count: 10_000))
    lines.append(String(repeating: "a", count: 100_000) + ".token=abc")
    lines.append(String(repeating: "--", count: 50_000) + "token x")
    lines.append(String(repeating: "eyJa.", count: 20_000))
    lines.append("token" + String(repeating: "\\", count: 100_000) + ":x")
    lines.append(String(repeating: "token%5C", count: 12_500) + "x")
    return lines
}()

private func windows(_ text: String, length: Int = 8) -> [String] {
    let characters = Array(text)
    guard characters.count >= length else { return [text] }
    return (0...(characters.count - length)).map { String(characters[$0..<($0 + length)]) }
}

@Suite struct RedactionMatrixTests {
    @Test(arguments: forms)
    fileprivate func noEightCharacterPieceOfASecretSurvives(form: Form) {
        for shape in shapes {
            let line = form.render(shape)
            let redacted = Redaction.redact(line)
            #expect(redacted.contains(Redaction.placeholder), "\(form): \(line)")
            // The raw value and every encoded spelling of it that appears in the line.
            let spellings = [shape, jsonEscaped(shape), jsonEscaped(jsonEscaped(shape)), shellDouble(shape),
                             percentEncoded(shape), percentEncoded(jsonEscaped(shape))]
            for spelling in spellings where line.contains(spelling) || spelling == shape {
                for piece in windows(spelling) {
                    #expect(!redacted.contains(piece), "\(form): '\(piece)' survived in \(redacted)")
                }
            }
            #expect(Redaction.redact(redacted) == redacted, "\(form): not idempotent: \(redacted)")
        }
    }

    @Test(arguments: adversarialLines)
    func anAdversarial100KBLineRedactsInBoundedTime(line: String) {
        let start = Date()
        let redacted = Redaction.redact(line)
        #expect(Date().timeIntervalSince(start) < 1, "took \(Date().timeIntervalSince(start)) s")
        #expect(Redaction.redact(redacted) == redacted)
    }

    @Test func noReviewerInputLeaksItsSecret() {
        for (line, secret) in reviewerInputs {
            let redacted = Redaction.redact(line)
            #expect(!redacted.contains(secret), "'\(secret)' survived in \(redacted)")
            #expect(Redaction.redact(redacted) == redacted, "not idempotent: \(redacted)")
        }
    }

    @Test(arguments: [String(repeating: "eyJ", count: 50_000), String(repeating: "sk-ant-", count: 50_000),
                      String(repeating: "eyJ ", count: 50_000), String(repeating: "token ", count: 50_000)])
    func fiftyThousandRepeatedTokenStartsRedactInBoundedTime(line: String) {
        let start = Date()
        let redacted = Redaction.redact(line)
        #expect(Date().timeIntervalSince(start) < 1, "took \(Date().timeIntervalSince(start)) s")
        #expect(Redaction.redact(redacted) == redacted)
    }

    @Test func aJSONLineIsRedactedFromTheFirstSecretKeyToItsEnd() {
        let redacted = Redaction.redact("{\"label\":\"Work\",\"accessToken\":\"k9v8u7t6s5\",\"n\":3}")
        #expect(redacted == "{\"label\":\"Work\",\"accessToken\":\"<redacted>\"")
    }

    @Test func redactionIsIdempotentOverTheWholeTable() {
        var lines = reviewerInputs.map(\.line) + adversarialLines
        for form in forms {
            lines += shapes.map { form.render($0) }
        }
        for line in lines {
            let once = Redaction.redact(line)
            #expect(Redaction.redact(once) == once, "not idempotent: \(once.prefix(200))")
            #expect(!Redaction.containsSecret(once), "counts as a secret: \(once.prefix(200))")
        }
    }

    @Test func aLineThatIsNotJSONIsRedactedFromTheFirstSecretKeyToItsEnd() {
        let redacted = Redaction.redact("ok=1 password: abc next=2\nline two")
        #expect(redacted == "ok=1 password: \"<redacted>\"\nline two")
    }

    @Test func aKeyNameOfAnyLengthIsFound() {
        let line = String(repeating: "a1", count: 100) + ".token=abcdefgh"
        let redacted = Redaction.redact(line)
        #expect(!redacted.contains("abcdefgh"))
        #expect(Redaction.redact(redacted) == redacted)
    }
}
