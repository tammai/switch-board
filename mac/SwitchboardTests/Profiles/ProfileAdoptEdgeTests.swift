import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct ProfileAdoptEdgeTests {
    @Test func aProfileWithIdentityButNoCredentialsIsRefused() async throws {
        let fixture = try ProfileFixture()
        try fixture.signedInProfile("acct-1", withCredentials: false)

        await #expect(throws: ProfileError.notSignedIn) {
            _ = try await fixture.manager.adopt(accountId: "acct-1", label: "Work", shareHistory: false)
        }
        #expect(try await fixture.vault.account(id: "acct-1") == nil)
    }

    @Test func anExistingAccountIdIsNotOverwritten() async throws {
        let fixture = try ProfileFixture()
        let existing = Account(
            id: "acct-1", label: "Kept", color: nil, email: nil, accountUuid: "u0", orgUuid: nil, orgName: nil,
            plan: nil, owner: .orca, orcaAccountId: "orca-1", removedInOrca: false,
            createdAt: fixture.clock.now(), updatedAt: fixture.clock.now(), orcaSyncedAt: nil)
        try await fixture.vault.save(existing)
        try fixture.signedInProfile("acct-1")

        await #expect(throws: ProfileError.accountExists) {
            _ = try await fixture.manager.adopt(accountId: "acct-1", label: "Work", shareHistory: false)
        }
        #expect(try await fixture.vault.account(id: "acct-1") == existing)
        #expect(try await fixture.vault.codeProfile(accountId: "acct-1") == nil)
    }
}
