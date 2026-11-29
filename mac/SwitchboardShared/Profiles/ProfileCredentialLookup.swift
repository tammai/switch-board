import Foundation

/// A profile's Claude Code credentials item; prints without the secret.
struct ProfileCredential: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The Keychain service the item was found under.
    let service: String
    /// The Keychain account.
    let account: String
    /// The item's content.
    let secret: SecretValue

    var description: String { "ProfileCredential(service: \(service), account: \(account), secret: \(secret))" }
    var debugDescription: String { description }
}

/// Finds a profile's credentials item through every path alias, never the default item (contract P4.4).
struct ProfileCredentialLookup: Sendable {
    let keychain: any KeychainClient
    /// The home folder `~/…` and `$HOME/…` aliases are spelled against.
    let home: URL
    /// The environment `$USER` is read from.
    let environment: [String: String]

    /// The first alias's item, or nil; a Keychain error other than "not found" is thrown.
    func find(configDir: URL) async throws -> ProfileCredential? {
        let account = ClaudeKeychainNaming.accountName(environment: environment)
        for alias in ClaudeKeychainNaming.pathAliases(configDir: configDir, home: home) {
            let service = ClaudeKeychainNaming.service(forConfigDir: alias)
            if let secret = try await keychain.readGenericPassword(service: service, account: account) {
                return ProfileCredential(service: service, account: account, secret: secret)
            }
        }
        return nil
    }

    /// The service of the first alias that has an item, asked without reading the secret (contract K5.1), or nil.
    func existingService(configDir: URL) async throws -> String? {
        let account = ClaudeKeychainNaming.accountName(environment: environment)
        for alias in ClaudeKeychainNaming.pathAliases(configDir: configDir, home: home) {
            let service = ClaudeKeychainNaming.service(forConfigDir: alias)
            if try await keychain.itemExists(service: service, account: account) { return service }
        }
        return nil
    }
}
