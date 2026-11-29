import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct ProfileRetryTests {
    @Test func anOrphanAccountTakesTheLoginAndLabelOfTheRetry() async throws {
        let fixture = try ProfileFixture()
        try fixture.signedInProfile("acct-1", accountUuid: "u1", orgUuid: "o1")
        let created = fixture.clock.now()
        try await fixture.vault.save(Account(
            id: "acct-1", label: "Old", color: nil, email: "old@example.com", accountUuid: "u0", orgUuid: nil,
            orgName: nil, plan: nil, owner: .switchboard, orcaAccountId: nil, removedInOrca: false,
            createdAt: created, updatedAt: created, orcaSyncedAt: nil))
        fixture.clock.advance(by: 60)

        let account = try await fixture.manager.adopt(accountId: "acct-1", label: "New", shareHistory: false)

        #expect(account.label == "New")
        #expect(account.accountUuid == "u1")
        #expect(account.orgUuid == "o1")
        #expect(account.email == "acct-1@example.com")
        #expect(account.createdAt == created)
        #expect(account.updatedAt == fixture.clock.now())
        #expect(try await fixture.vault.account(id: "acct-1") == account)
        #expect(try await fixture.vault.codeProfile(accountId: "acct-1") != nil)
    }

    @Test func anOrcaAccountWithTheSameIdIsNeverTreatedAsAnOrphan() async throws {
        let fixture = try ProfileFixture()
        try fixture.signedInProfile("acct-1")
        try await fixture.vault.save(Account(
            id: "acct-1", label: "Orca", color: nil, email: nil, accountUuid: "u1", orgUuid: "o1", orgName: nil,
            plan: nil, owner: .orca, orcaAccountId: "o-1", removedInOrca: false,
            createdAt: fixture.clock.now(), updatedAt: fixture.clock.now(), orcaSyncedAt: nil))

        await #expect(throws: ProfileError.accountExists) {
            _ = try await fixture.manager.adopt(accountId: "acct-1", label: "Work", shareHistory: false)
        }
    }
}

@Suite struct ProfileCaseClashTests {
    @Test func anIdThatOnlyDiffersInCaseFromAnExistingFolderIsRefused() async throws {
        let fixture = try ProfileFixture()
        let sharing = ProfileSharing(root: fixture.home.root)
        try fixture.signedInProfile("acct-1")
        let variant = fixture.home.root.profilesDir.appendingPathComponent("ACCT-1").path
        // On a case-sensitive volume the two ids are two folders and nothing clashes.
        guard FileManager.default.fileExists(atPath: variant) else { return }

        #expect(throws: ProfileError.accountExists) { _ = try sharing.createHome(accountId: "ACCT-1") }
        #expect(throws: ProfileError.accountExists) { _ = try sharing.share(accountId: "ACCT-1", shareHistory: false) }
        await #expect(throws: ProfileError.accountExists) {
            _ = try await fixture.manager.adopt(accountId: "ACCT-1", label: "Again", shareHistory: false)
        }
        #expect(try await fixture.vault.accounts().allSatisfy { $0.id != "ACCT-1" })
    }
}
