import Foundation

/// One usage window as reported: figure 0–100 and reset time, each nil when unknown.
struct UsageWindow: Equatable, Sendable {
    var pct: Double?
    var resetsAt: Date?
}

/// Reads the figure and reset fields shared by the endpoint and the statusLine payload (contract U1).
enum UsageFields {
    /// `used_percentage`, else `utilization`, when it is a finite number in 0…100; nil otherwise, never 0.
    static func percent(_ object: [String: Any]) -> Double? {
        // [verify S3] both fields are taken as 0–100; `utilization` as a 0–1 fraction would read as under 1 %.
        if let value = number(object["used_percentage"]) { return (0...100).contains(value) ? value : nil }
        if object["used_percentage"] != nil, !(object["used_percentage"] is NSNull) { return nil }
        guard let value = number(object["utilization"]) else { return nil }
        return (0...100).contains(value) ? value : nil
    }

    /// `resets_at` as epoch seconds, epoch milliseconds (above 1e10) or an ISO 8601 string.
    static func date(_ value: Any?) -> Date? {
        if let seconds = number(value) {
            return Date(timeIntervalSince1970: seconds > 1e10 ? seconds / 1000 : seconds)
        }
        guard let text = value as? String else { return nil }
        return isoFractional.date(from: text) ?? iso.date(from: text)
    }

    /// The figure and reset of a window object.
    static func window(_ object: [String: Any]) -> UsageWindow {
        UsageWindow(pct: percent(object), resetsAt: date(object["resets_at"]))
    }

    /// A JSON number that is finite and not a boolean.
    static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let double = number.doubleValue
        return double.isFinite ? double : nil
    }

    nonisolated(unsafe) private static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    nonisolated(unsafe) private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}
