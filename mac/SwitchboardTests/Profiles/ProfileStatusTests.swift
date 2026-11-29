import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct ProfileStatusTests {
    @Test func aMissingFolderIsMissing() async throws {
        let fixture = try ProfileFixture()
        let dir = fixture.home.url.appendingPathComponent("gone/home", isDirectory: true)
        #expect(try await fixture.manager.status(configDir: dir) == .missing)
    }

    @Test func aFileWhereTheFolderShouldBeIsMissing() async throws {
        let fixture = try ProfileFixture()
        let file = try fixture.home.write("x", to: "gone/home")
        #expect(try await fixture.manager.status(configDir: file) == .missing)
    }

    @Test func aFolderWithoutIdentityNeedsSignIn() async throws {
        let fixture = try ProfileFixture()
        let dir = try ProfileSharing(root: fixture.home.root).createHome(accountId: "acct-1")
        #expect(try await fixture.manager.status(configDir: dir) == .needsSignIn)
        #expect(fixture.keychain.recordedLookups.isEmpty)
    }

    @Test func anUnknownIdentityNeedsSignIn() async throws {
        let fixture = try ProfileFixture()
        let dir = try ProfileSharing(root: fixture.home.root).createHome(accountId: "acct-1")
        try Data("garbage".utf8).write(to: dir.appendingPathComponent(".claude.json"))
        #expect(try await fixture.manager.status(configDir: dir) == .needsSignIn)
    }

    @Test func anIdentityWithoutCredentialsNeedsSignIn() async throws {
        let fixture = try ProfileFixture()
        let dir = try fixture.signedInProfile("acct-1", withCredentials: false)
        #expect(try await fixture.manager.status(configDir: dir) == .needsSignIn)
    }

    @Test func anIdentityWithOnlyTheDefaultItemNeedsSignIn() async throws {
        let fixture = try ProfileFixture()
        let dir = try fixture.signedInProfile("acct-1", withCredentials: false)
        fixture.keychain.seed(service: "Claude Code-credentials", account: "someone", data: fakeCredentialBytes())
        #expect(try await fixture.manager.status(configDir: dir) == .needsSignIn)
    }

    @Test func anIdentityWithCredentialsIsReady() async throws {
        let fixture = try ProfileFixture()
        let dir = try fixture.signedInProfile("acct-1")
        #expect(try await fixture.manager.status(configDir: dir) == .ready)
    }
}
