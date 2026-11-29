import Foundation

/// A JSON value, as written to or read from an owned key in a user's JSON file.
public indirect enum JSONValue: Sendable, Equatable {
    public static func == (lhs: JSONValue, rhs: JSONValue) -> Bool {
        switch (lhs, rhs) {
        case (.null, .null): true
        case let (.bool(left), .bool(right)): left == right
        case let (.integer(left), .integer(right)): left == right
        case let (.number(left), .number(right)): left == right
        // A whole number reads back as .integer whichever case wrote it.
        case let (.integer(left), .number(right)), let (.number(right), .integer(left)): Double(left) == right
        case let (.string(left), .string(right)): left == right
        case let (.array(left), .array(right)): left == right
        case let (.object(left), .object(right)): left == right
        default: false
        }
    }

    case null
    case bool(Bool)
    /// A whole number, kept exact (a Double loses precision above 2^53).
    case integer(Int64)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init?(foundation value: Any) {
        switch value {
        case is NSNull: self = .null
        case let number as NSNumber:
            // JSONSerialization returns booleans as NSNumber; CFBoolean tells them apart.
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                self = .bool(number.boolValue)
            } else if !CFNumberIsFloatType(number) {
                self = .integer(number.int64Value)
            } else {
                self = .number(number.doubleValue)
            }
        case let string as String: self = .string(string)
        case let array as [Any]:
            guard let items = Self.convert(array) else { return nil }
            self = .array(items)
        case let dictionary as [String: Any]:
            guard let object = Self.convert(dictionary) else { return nil }
            self = .object(object)
        default: return nil
        }
    }

    private static func convert(_ array: [Any]) -> [JSONValue]? {
        var items: [JSONValue] = []
        for item in array {
            guard let value = JSONValue(foundation: item) else { return nil }
            items.append(value)
        }
        return items
    }

    private static func convert(_ dictionary: [String: Any]) -> [String: JSONValue]? {
        var object: [String: JSONValue] = [:]
        for (key, item) in dictionary {
            guard let value = JSONValue(foundation: item) else { return nil }
            object[key] = value
        }
        return object
    }

    var foundation: Any {
        switch self {
        case .null: NSNull()
        case .bool(let value): value
        case .integer(let value): NSNumber(value: value)
        case .number(let value): value
        case .string(let value): value
        case .array(let items): items.map(\.foundation)
        case .object(let object): object.mapValues(\.foundation)
        }
    }
}
