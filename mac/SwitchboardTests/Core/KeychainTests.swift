import Foundation
import Testing
@testable import SwitchboardShared

private let sharedSources = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // Core
    .deletingLastPathComponent() // SwitchboardTests
    .deletingLastPathComponent() // mac
    .appendingPathComponent("SwitchboardShared")

@Suite struct KeychainTests {
    @Test func noSourceFileWritesOrDeletesAKeychainItem() throws {
        let enumerator = try #require(FileManager.default.enumerator(at: sharedSources,
                                                                     includingPropertiesForKeys: nil))
        var scanned = 0
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            scanned += 1
            let source = try String(contentsOf: file, encoding: .utf8)
            for call in ["SecItemAdd", "SecItemUpdate", "SecItemDelete", "SecKeychainItemModify",
                         "SecKeychainAddGenericPassword", "SecKeychainItemDelete", "SecKeychainItemSetAccess",
                         "add-generic-password", "delete-generic-password", "add-internet-password",
                         "delete-internet-password"] {
                #expect(!source.contains(call), "\(file.lastPathComponent) calls \(call)")
            }
        }
        #expect(scanned > 0)
    }

    @Test func theFakeReturnsASecretOnlyForTheExactServiceAndAccount() async throws {
        let keychain = FakeKeychain()
        keychain.seed(service: "Claude Code-credentials-1a2b3c4d", account: "someone", data: Data("{}".utf8))

        let hit = try await keychain.readGenericPassword(service: "Claude Code-credentials-1a2b3c4d",
                                                         account: "someone")
        #expect(hit?.withData { $0 } == Data("{}".utf8))
        #expect(try await keychain.readGenericPassword(service: "Claude Code-credentials", account: "someone") == nil)
        #expect(try await keychain.readGenericPassword(service: "Claude Code-credentials-1a2b3c4d",
                                                       account: "claude-code-user") == nil)
        #expect(keychain.recordedLookups.count == 3)
    }

    @Test func theSystemClientIsUsableThroughTheProtocol() {
        let client: any KeychainClient = SystemKeychainClient()
        #expect(client is SystemKeychainClient)
    }
}
