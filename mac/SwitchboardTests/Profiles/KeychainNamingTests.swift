import Foundation
import Testing
@testable import SwitchboardShared

/// `realpath(3)` of `url`; Foundation's resolvingSymlinksInPath keeps `/var` where the real path is `/private/var`.
func realPathOf(_ url: URL) -> String {
    guard let resolved = realpath(url.path, nil) else { return url.path }
    defer { free(resolved) }
    return String(cString: resolved)
}

@Suite struct KeychainNamingTests {
    @Test func theDefaultServiceIsClaudeCodeCredentials() {
        #expect(ClaudeKeychainNaming.defaultService == "Claude Code-credentials")
    }

    @Test func aProfileServiceIsTheFirstEightHexOfTheSHA256OfThePath() {
        // printf '%s' <path> | shasum -a 256 → dc945b0b…
        let path = "/Users/someone/Library/Application Support/Switchboard/claude-profiles/a/home"
        #expect(ClaudeKeychainNaming.service(forConfigDir: path) == "Claude Code-credentials-dc945b0b")
    }

    @Test func thePathIsHashedInNFC() {
        let precomposed = "/Users/someone/caf\u{00E9}"
        let decomposed = "/Users/someone/cafe\u{0301}"
        // printf '%s' "/Users/someone/café" (NFC bytes) | shasum -a 256 → 67eff86d…
        #expect(ClaudeKeychainNaming.service(forConfigDir: precomposed) == "Claude Code-credentials-67eff86d")
        #expect(ClaudeKeychainNaming.service(forConfigDir: decomposed) == "Claude Code-credentials-67eff86d")
    }

    @Test(arguments: [
        ("someone", "someone"),
        ("some.one_2-x", "some.one_2-x"),
        ("someone@example.com", "claude-code-user"),
        ("some one", "claude-code-user"),
        ("søren", "claude-code-user"),
        ("", "claude-code-user")
    ])
    func theKeychainAccountIsUserWhenItIsPlainElseClaudeCodeUser(user: String, expected: String) {
        #expect(ClaudeKeychainNaming.accountName(environment: ["USER": user]) == expected)
    }

    @Test func anUnsetUserIsClaudeCodeUser() {
        #expect(ClaudeKeychainNaming.accountName(environment: [:]) == "claude-code-user")
    }

    @Test func aPathOutsideHomeHasOnlyItsLiteralAndRealpathSpellings() throws {
        let home = try TempHome()
        let elsewhere = try TempHome()
        let dir = elsewhere.url.appendingPathComponent("p", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let aliases = ClaudeKeychainNaming.pathAliases(configDir: dir, home: home.url)

        let real = realPathOf(dir)
        let expected = dir.path == real ? [dir.path, dir.path + "/"] : [dir.path, dir.path + "/", real, real + "/"]
        #expect(aliases == expected)
    }
}
