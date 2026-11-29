import Foundation

/// Turns a usage endpoint body into a reading; a shape it doesn't recognise gives `unknown` with no figures
/// (contract U3.2). [verify S3]
enum EndpointUsageParser {
    /// The reading for `accountId` from a 200 body.
    static func snapshot(body: Data, accountId: String, fetchedAt: Date) -> UsageSnapshot {
        let raw = UsageSnapshot.rawText(body)
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let parsed = parse(object) else {
            return .unknown(accountId: accountId, source: .endpoint, fetchedAt: fetchedAt, raw: raw)
        }
        return UsageSnapshot(id: nil, accountId: accountId, source: .endpoint, fiveHourPct: parsed.fiveHour?.pct,
                             sevenDayPct: parsed.sevenDay?.pct, scopedWeekly: parsed.scoped,
                             extraUsage: parsed.extraUsage, fiveHourResetsAt: parsed.fiveHour?.resetsAt,
                             sevenDayResetsAt: parsed.sevenDay?.resetsAt, fetchedAt: fetchedAt, status: .fresh,
                             raw: raw)
    }

    private struct Parsed {
        var fiveHour: UsageWindow?
        var sevenDay: UsageWindow?
        var scoped: [ScopedWeeklyUsage]?
        var extraUsage: String?
    }

    private static func parse(_ object: [String: Any]) -> Parsed? {
        guard let fiveHour = optionalWindow(object["five_hour"]),
              let sevenDay = optionalWindow(object["seven_day"]),
              let scoped = scopedWeekly(object["limits"]),
              let extraUsage = extraUsageText(object["extra_usage"]) else { return nil }
        let parsed = Parsed(fiveHour: fiveHour.value, sevenDay: sevenDay.value,
                            scoped: scoped.value?.isEmpty == false ? scoped.value : nil, extraUsage: extraUsage.value)
        let anyFigure = parsed.fiveHour?.pct != nil || parsed.sevenDay?.pct != nil
            || parsed.scoped?.contains { $0.pct != nil } == true
        return anyFigure ? parsed : nil
    }

    /// Outer nil: the key has the wrong type (the shape changed). Inner nil: absent or null.
    private struct Field<Value> {
        let value: Value?
    }

    private static func optionalWindow(_ value: Any?) -> Field<UsageWindow>? {
        if value == nil || value is NSNull { return Field(value: nil) }
        guard let object = value as? [String: Any] else { return nil }
        let window = UsageFields.window(object)
        return Field(value: window.pct == nil && window.resetsAt == nil ? nil : window)
    }

    private static func scopedWeekly(_ value: Any?) -> Field<[ScopedWeeklyUsage]>? {
        if value == nil || value is NSNull { return Field(value: nil) }
        guard let entries = value as? [Any] else { return nil }
        let scoped = entries.compactMap { entry -> ScopedWeeklyUsage? in
            guard let entry = entry as? [String: Any], entry["kind"] as? String == "weekly_scoped",
                  let scope = entry["scope"] as? [String: Any], let model = scope["model"] as? [String: Any],
                  let name = model["display_name"] as? String, !name.isEmpty else { return nil }
            let window = UsageFields.window(entry)
            return ScopedWeeklyUsage(model: name, pct: window.pct, resetsAt: window.resetsAt)
        }
        return Field(value: scoped)
    }

    private static func extraUsageText(_ value: Any?) -> Field<String>? {
        if value == nil || value is NSNull { return Field(value: nil) }
        guard let object = value as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return nil }
        return Field(value: String(data: data, encoding: .utf8))
    }
}

extension UsageSnapshot {
    /// Payloads larger than this keep no `raw` text: real ones are a few hundred bytes.
    static let maxRawBytes = 16 * 1024

    /// A JSON payload as redacted text for `raw` (a json column); nil when it is too large or not JSON, and
    /// `{"redacted":true}` when redaction cut it so it no longer parses (contract C1.2).
    static func rawText(_ payload: Data) -> String? {
        guard payload.count <= maxRawBytes, (try? JSONSerialization.jsonObject(with: payload)) != nil,
              let text = String(data: payload, encoding: .utf8) else { return nil }
        let redacted = Redaction.redact(text)
        return (try? JSONSerialization.jsonObject(with: Data(redacted.utf8))) != nil ? redacted : #"{"redacted":true}"#
    }

    /// A reading with no figures: the source answered but nothing in it can be trusted.
    static func unknown(accountId: String, source: UsageSource, fetchedAt: Date, raw: String? = nil,
                        status: UsageStatus = .unknown) -> UsageSnapshot {
        UsageSnapshot(id: nil, accountId: accountId, source: source, fiveHourPct: nil, sevenDayPct: nil,
                      scopedWeekly: nil, extraUsage: nil, fiveHourResetsAt: nil, sevenDayResetsAt: nil,
                      fetchedAt: fetchedAt, status: status, raw: raw)
    }
}
