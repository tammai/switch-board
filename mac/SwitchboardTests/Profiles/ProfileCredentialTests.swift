import Foundation
import Testing
@testable import SwitchboardShared

/// A Keychain whose every read fails with `status`.
struct FailingKeychain: KeychainClient {
    let status: Int32

    func readGenericPassword(service: String, account: String) async throws -> SecretValue? {
        throw KeychainError(status: status)
    }

    func itemExists(service: String, account: String) async throws -> Bool {
        throw KeychainError(status: status)
    }
}

/// A fake secret assembled at run time so no token-like literal sits in the source.
func fakeCredentialBytes() -> Data {
    Data(("{\"claudeAiOauth\":{\"accessToken\":\"" + "sk-ant-" + "oat01-" + String(repeating: "Zq9", count: 20)
        + "\"}}").utf8)
}

@Suite struct ProfileCredentialTests {
    /// A profile folder reached through a symlink: `<home>/link` → `<home>/real/home`.
    private func linkedProfile(_ home: TempHome) throws -> (link: URL, real: URL) {
        let real = home.url.appendingPathComponent("real/home", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let link = home.url.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        return (link, real)
    }

    @Test func aliasesCoverLiteralRealpathTildeAndHomeSpellingsWithAndWithoutSlash() throws {
        let home = try TempHome()
        let (link, real) = try linkedProfile(home)

        let aliases = ClaudeKeychainNaming.pathAliases(configDir: link, home: home.url)

        let realPath = realPathOf(real)
        let expected = [
            link.path, link.path + "/",
            realPath, realPath + "/",
            "~/link", "~/link/",
            "$HOME/link", "$HOME/link/",
            "~/real/home", "~/real/home/",
            "$HOME/real/home", "$HOME/real/home/"
        ]
        #expect(Set(aliases) == Set(expected))
        #expect(aliases.count == expected.count)
        #expect(aliases.first == link.path)
    }

    @Test(arguments: ["literal", "literal/", "real", "real/", "~", "~/", "$HOME", "$HOME/", "~real", "$HOMEreal/"])
    func anItemStoredUnderAnyAliasIsFound(spelling: String) async throws {
        let home = try TempHome()
        let (link, real) = try linkedProfile(home)
        let stored: String = switch spelling {
        case "literal": link.path
        case "literal/": link.path + "/"
        case "real": realPathOf(real)
        case "real/": realPathOf(real) + "/"
        case "~": "~/link"
        case "~/": "~/link/"
        case "$HOME": "$HOME/link"
        case "$HOME/": "$HOME/link/"
        case "~real": "~/real/home"
        default: "$HOME/real/home/"
        }
        let keychain = FakeKeychain()
        let service = ClaudeKeychainNaming.service(forConfigDir: stored)
        keychain.seed(service: service, account: "someone", data: fakeCredentialBytes())
        let lookup = ProfileCredentialLookup(keychain: keychain, home: home.url, environment: ["USER": "someone"])

        let found = try await lookup.find(configDir: link)

        #expect(found?.service == service)
        #expect(found?.account == "someone")
    }

    @Test func theAccountRuleIsUsedForEveryLookup() async throws {
        let home = try TempHome()
        let (link, _) = try linkedProfile(home)
        let keychain = FakeKeychain()
        keychain.seed(service: ClaudeKeychainNaming.service(forConfigDir: link.path), account: "someone@example.com",
                      data: fakeCredentialBytes())
        let lookup = ProfileCredentialLookup(keychain: keychain, home: home.url,
                                             environment: ["USER": "someone@example.com"])

        #expect(try await lookup.find(configDir: link) == nil)
        #expect(keychain.recordedLookups.allSatisfy { $0.account == "claude-code-user" })
    }

    @Test func aProfileNeverFallsBackToTheDefaultItem() async throws {
        let home = try TempHome()
        let (link, _) = try linkedProfile(home)
        let keychain = FakeKeychain()
        keychain.seed(service: "Claude Code-credentials", account: "someone", data: fakeCredentialBytes())
        let lookup = ProfileCredentialLookup(keychain: keychain, home: home.url, environment: ["USER": "someone"])

        #expect(try await lookup.find(configDir: link) == nil)
        #expect(!keychain.recordedLookups.isEmpty)
        #expect(keychain.recordedLookups.allSatisfy { $0.service != ClaudeKeychainNaming.defaultService })
        #expect(keychain.recordedLookups.allSatisfy { $0.service.hasPrefix("Claude Code-credentials-") })
    }

    @Test func aKeychainErrorIsReportedNotTreatedAsNoItem() async throws {
        let home = try TempHome()
        let (link, _) = try linkedProfile(home)
        let lookup = ProfileCredentialLookup(keychain: FailingKeychain(status: -25_293), home: home.url,
                                             environment: ["USER": "someone"])

        await #expect(throws: KeychainError(status: -25_293)) {
            _ = try await lookup.find(configDir: link)
        }
    }

    @Test func aFoundItemPrintsRedacted() async throws {
        let home = try TempHome()
        let (link, _) = try linkedProfile(home)
        let keychain = FakeKeychain()
        keychain.seed(service: ClaudeKeychainNaming.service(forConfigDir: link.path), account: "someone",
                      data: fakeCredentialBytes())
        let lookup = ProfileCredentialLookup(keychain: keychain, home: home.url, environment: ["USER": "someone"])

        let found = try #require(try await lookup.find(configDir: link))

        for text in [String(describing: found), String(reflecting: found), "\(found.secret)"] {
            #expect(!text.contains("sk-ant-"))
            #expect(!text.contains("Zq9Zq9"))
        }
    }
}
