import Foundation
import os

/// Removes token-like strings from text before it is logged or stored (contract C2).
///
/// Deliberately simple, because every attempt to find where a secret value ends leaked: from the first secret
/// key on a line, the rest of the line is redacted, JSON included. Over-redacting the rest of a line is
/// accepted; a leak is not.
enum Redaction {
    static let placeholder = "<redacted>"

    // A key is secret when its name ends in one of these words (`ANTHROPIC_AUTH_TOKEN`, `x-api-key`,
    // `oauthAccessToken`). Only the word itself is searched for, so a name of any length is found, and
    // `max_tokens` isn't secret because a separator must follow the word.
    private static let secretKeyWords = "token|secret|password|passwd|passphrase|api[_-]?key|apikey"
        + "|access[_-]?key|secret[_-]?key|credentials?|session[_-]?key|private[_-]?key|cookie"
    private static let secretKey = regex(#"(?i)(?:(?:"# + secretKeyWords + #"|(?:proxy-)?authorization)"#
        // The key's closing quote after any number of escapes (raw or `%5C`), nested JSON at any depth, or as an
        // HTML entity or `\u0022`.
        + #"(?:(?:\\|%5[Cc])*(?:["']|%22)|&quot;|\\u0022)?(?:[ \t]|%20)*(?:=>|[:=]|%3A|%3D)(?:[ \t]|%20)*"#
        + #"|(?<![A-Za-z0-9_\-])--[A-Za-z0-9_\-]{0,64}?(?:"# + secretKeyWords + #")[ \t]+"#
        + #"|\bbearer[ \t]+)"#)

    static func redact(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { redactBareTokens(redactSecretKey(String($0))) }
            .joined(separator: "\n")
    }

    static func containsSecret(_ text: String) -> Bool {
        redact(text) != text
    }

    // MARK: Secret keys

    private static func redactSecretKey(_ line: String) -> String {
        guard let match = secretKey.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              let range = Range(match.range, in: line) else { return line }
        return String(line[..<range.upperBound]) + "\"\(placeholder)\""
    }

    // MARK: Bare tokens

    // One pass over the line: each run of token characters is read once and judged once, so the cost is linear
    // however many token starts (`eyJ`, `sk-ant-`) the line holds.
    private static func redactBareTokens(_ line: String) -> String {
        let units = Array(line.utf16)
        var output: [UInt16] = []
        output.reserveCapacity(units.count)
        var index = 0
        while index < units.count {
            guard isTokenUnit(units[index]) else {
                output.append(units[index])
                index += 1
                continue
            }
            var end = index
            while end < units.count && isTokenUnit(units[end]) { end += 1 }
            output.append(contentsOf: redactedRun(units[index..<end]))
            index = end
        }
        return String(decoding: output, as: UTF16.self)
    }

    private static let placeholderUnits = Array(placeholder.utf16)
    private static let skAnt = Array("sk-ant-".utf16)
    private static let jwtStart = Array("eyJ".utf16)
    private static let dot = UInt16(UInt8(ascii: "."))

    // An `sk-ant-` key or a JWT (`eyJ…` with a dot after it) is redacted to the end of the run; otherwise each
    // dot-separated piece of 40+ characters mixing letters and digits is redacted (UUIDs are 36).
    private static func redactedRun(_ run: ArraySlice<UInt16>) -> [UInt16] {
        let lastDot = run.lastIndex(of: dot)
        var position = run.startIndex
        while position < run.endIndex {
            let isKey = run[position...].starts(with: skAnt)
            let isJWT = run[position...].starts(with: jwtStart) && (lastDot.map { $0 > position } ?? false)
            if isKey || isJWT {
                return redactedPieces(run[run.startIndex..<position]) + placeholderUnits
            }
            position += 1
        }
        return redactedPieces(run)
    }

    private static func redactedPieces(_ run: ArraySlice<UInt16>) -> [UInt16] {
        var output: [UInt16] = []
        var start = run.startIndex
        for position in run.indices where run[position] == dot {
            output += redactedPiece(run[start..<position]) + [dot]
            start = position + 1
        }
        return output + redactedPiece(run[start..<run.endIndex])
    }

    private static func redactedPiece(_ piece: ArraySlice<UInt16>) -> [UInt16] {
        guard piece.count >= 40,
              piece.contains(where: { (0x30...0x39).contains($0) }),
              piece.contains(where: { (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) }) else {
            return Array(piece)
        }
        return placeholderUnits
    }

    // Letters, digits and `_ - + = .`: the characters of keys, JWTs and base64url tokens.
    private static func isTokenUnit(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x5F, 0x2D, 0x2B, 0x3D, 0x2E: true
        default: false
        }
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // The patterns are constants; a typo must fail every test run, not ship.
        // swiftlint:disable:next force_try
        try! NSRegularExpression(pattern: pattern)
    }
}

/// Log severity.
public enum LogLevel: Sendable {
    case info, error
}

/// A logger whose every line is redacted before it reaches the sink (os.Logger unless one is injected).
public struct AppLog: Sendable {
    private let sink: @Sendable (LogLevel, String) -> Void

    /// A logger for `category`; `sink` receives already-redacted text.
    public init(category: String, sink: (@Sendable (LogLevel, String) -> Void)? = nil) {
        if let sink {
            self.sink = sink
        } else {
            let logger = Logger(subsystem: "dev.tammai.switchboard", category: category)
            self.sink = { level, text in
                switch level {
                case .info: logger.info("\(text, privacy: .public)")
                case .error: logger.error("\(text, privacy: .public)")
                }
            }
        }
    }

    /// Logs an informational line, redacted.
    public func info(_ message: String) { sink(.info, Redaction.redact(message)) }

    /// Logs an error line, redacted.
    public func error(_ message: String) { sink(.error, Redaction.redact(message)) }
}
