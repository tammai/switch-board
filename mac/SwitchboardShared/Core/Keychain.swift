import Foundation
import LocalAuthentication
import Security

/// A Keychain secret; prints as `<redacted>` and can't be encoded, so it never reaches a log or the store.
public struct SecretValue: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    private let data: Data

    /// Wraps secret bytes.
    public init(_ data: Data) {
        self.data = data
    }

    /// Gives the secret bytes to `body` only.
    public func withData<R>(_ body: (Data) throws -> R) rethrows -> R {
        try body(data)
    }

    public var description: String { Redaction.placeholder }
    public var debugDescription: String { Redaction.placeholder }
}

/// Read-only Keychain access: Switchboard never adds, changes or deletes an item (constitution I).
public protocol KeychainClient: Sendable {
    /// The generic-password item for exactly this service and account, or nil if there is none.
    func readGenericPassword(service: String, account: String) async throws -> SecretValue?
    /// Whether that item exists, without returning its secret (no access prompt for the real Keychain).
    func itemExists(service: String, account: String) async throws -> Bool
}

extension KeychainClient {
    /// For clients that can only read; `SystemKeychainClient` answers without reading the secret.
    public func itemExists(service: String, account: String) async throws -> Bool {
        try await readGenericPassword(service: service, account: account) != nil
    }
}

/// A Keychain error other than "not found".
public struct KeychainError: Error, Equatable {
    /// The `OSStatus` the Keychain returned.
    public let status: Int32
}

/// The real Keychain (may show the system's access prompt); tests use a fake instead.
public struct SystemKeychainClient: KeychainClient {
    /// The login Keychain of the current user.
    public init() {}

    public func itemExists(service: String, account: String) async throws -> Bool {
        let status = SecItemCopyMatching(Self.existenceQuery(service: service, account: account) as CFDictionary, nil)
        switch status {
        case errSecSuccess: return true
        case errSecItemNotFound: return false
        default: throw KeychainError(status: status)
        }
    }

    /// Asks for no data, attributes or reference, and forbids any prompt: a locked Keychain fails with
    /// `errSecInteractionNotAllowed`, reported as an error, never as "signed out" **[verify S1]**.
    static func existenceQuery(service: String, account: String) -> [String: Any] {
        let context = LAContext()
        context.interactionNotAllowed = true
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: context
        ]
    }

    public func readGenericPassword(service: String, account: String) async throws -> SecretValue? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { throw KeychainError(status: errSecDecode) }
            return SecretValue(data)
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError(status: status)
        }
    }
}
