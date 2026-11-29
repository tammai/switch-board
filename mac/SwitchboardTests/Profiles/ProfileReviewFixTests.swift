import Foundation
import Testing
@testable import SwitchboardShared

/// Symlinked managed paths, partial share failures, and path and id spellings.
@Suite struct ProfileManagedPathTests {
    @Test func aSymlinkedProfilesFolderIsRefusedAndNothingIsWrittenThere() throws {
        let home = try TempHome()
        let elsewhere = home.url.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.root.appSupportDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: home.root.profilesDir, withDestinationURL: elsewhere)
        let sharing = ProfileSharing(root: home.root)

        #expect(throws: ProfileError.notAFolder) { _ = try sharing.createHome(accountId: "a") }
        #expect(throws: ProfileError.notAFolder) { _ = try sharing.share(accountId: "a", shareHistory: false) }
        #expect(treeSnapshot(elsewhere).isEmpty)
    }

    @Test func adoptingASymlinkedHomeIsRefused() async throws {
        let fixture = try ProfileFixture()
        let other = try fixture.signedInProfile("other")
        let parent = fixture.home.root.profilesDir.appendingPathComponent("acct-1", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: parent.appendingPathComponent("home"), withDestinationURL: other)

        await #expect(throws: ProfileError.notAFolder) {
            _ = try await fixture.manager.adopt(accountId: "acct-1", label: "Work", shareHistory: false)
        }
        #expect(try await fixture.vault.account(id: "acct-1") == nil)
    }

    @Test func anExistingWiderFolderIsMadePrivate() throws {
        let home = try TempHome()
        let sharing = ProfileSharing(root: home.root)
        let created = try sharing.createHome(accountId: "a")
        chmod(created.path, 0o755)
        chmod(created.deletingLastPathComponent().path, 0o755)

        _ = try sharing.createHome(accountId: "a")

        #expect(try posixMode(created) == 0o700)
        #expect(try posixMode(created.deletingLastPathComponent()) == 0o700)
    }

    @Test(arguments: ["System", "SYSTEM"])
    func theReservedIdIsRefusedInAnyCase(accountId: String) throws {
        let home = try TempHome()
        #expect(throws: ProfileError.invalidAccountId) {
            _ = try ProfileSharing(root: home.root).createHome(accountId: accountId)
        }
    }
}

@Suite struct ProfileShareFailureTests {
    @Test func aDanglingSourceIsMissingAndCreatesNothing() throws {
        let home = try TempHome()
        try FileManager.default.createDirectory(at: home.root.claudeDefaultDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: home.root.claudeDefaultDir.appendingPathComponent("skills").path,
            withDestinationPath: home.url.appendingPathComponent("gone").path)
        let sharing = ProfileSharing(root: home.root)
        let profile = try sharing.createHome(accountId: "a")

        let outcomes = try sharing.share(accountId: "a", shareHistory: false)

        #expect(outcomes.first { $0.name == "skills" }?.outcome == .sourceMissing)
        #expect(treeSnapshot(profile).isEmpty)
    }

    @Test func aNameThatFailsIsReportedAndTheOthersStillRun() throws {
        let home = try TempHome()
        try home.write("x", to: ".claude/skills/keep.md")
        try home.write("x", to: ".claude/agents/keep.md")
        let sharing = ProfileSharing(root: home.root)
        let profile = try sharing.createHome(accountId: "a")
        try FileManager.default.createSymbolicLink(
            atPath: profile.appendingPathComponent("skills").path,
            withDestinationPath: home.root.claudeDefaultDir.appendingPathComponent("skills").path)
        chmod(profile.path, 0o500)
        defer { chmod(profile.path, 0o700) }

        let outcomes = try sharing.share(accountId: "a", shareHistory: false)

        let byName = Dictionary(uniqueKeysWithValues: outcomes.map { ($0.name, $0.outcome) })
        #expect(byName["skills"] == .alreadyLinked)
        #expect(byName["agents"] == .failed)
        #expect(byName["plugins"] == .sourceMissing)
        #expect(outcomes.count == ProfileSharing.sharedNames.count)
    }
}

@Suite struct ProfileAdoptReviewTests {
    @Test func anAccountLeftWithoutItsProfileIsCompletedOnRetry() async throws {
        let fixture = try ProfileFixture()
        let dir = try fixture.signedInProfile("acct-1")
        let orphan = Account(
            id: "acct-1", label: "Work", color: nil, email: "acct-1@example.com", accountUuid: "u1", orgUuid: "o1",
            orgName: "Org o1", plan: nil, owner: .switchboard, orcaAccountId: nil, removedInOrca: false,
            createdAt: fixture.clock.now(), updatedAt: fixture.clock.now(), orcaSyncedAt: nil)
        try await fixture.vault.save(orphan)

        let account = try await fixture.manager.adopt(accountId: "acct-1", label: "Work", shareHistory: false)

        #expect(account.id == "acct-1")
        #expect(try await fixture.vault.codeProfile(accountId: "acct-1")?.configDir == dir.path)
        #expect(try await fixture.vault.accounts().filter { $0.id == "acct-1" }.count == 1)
    }

    @Test func anEmptyOrganisationCountsAsNone() async throws {
        let fixture = try ProfileFixture()
        try fixture.signedInProfile("acct-1", orgUuid: nil)
        _ = try await fixture.manager.adopt(accountId: "acct-1", label: "Me", shareHistory: false)
        try fixture.signedInProfile("acct-2", orgUuid: "")

        await #expect(throws: ProfileError.duplicate(existingAccountId: "acct-1")) {
            _ = try await fixture.manager.adopt(accountId: "acct-2", label: "Again", shareHistory: false)
        }
    }

    @Test func emptyOptionalIdentityStringsReadAsAbsent() throws {
        let home = try TempHome()
        let dir = home.url.appendingPathComponent("p", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"oauthAccount": {"accountUuid": "u1", "organizationUuid": "", "emailAddress": ""}}"#.utf8)
            .write(to: dir.appendingPathComponent(".claude.json"))

        #expect(ProfileIdentityReader.read(configDir: dir) == .signedIn(ProfileIdentity(
            accountUuid: "u1", email: nil, orgUuid: nil, orgName: nil)))
    }

    @Test func sharedLinksFollowTheShareHistoryFlag() async throws {
        let fixture = try ProfileFixture()
        try fixture.home.write("x", to: ".claude/projects/keep.md")
        try fixture.signedInProfile("acct-1")
        _ = try ProfileSharing(root: fixture.home.root).share(accountId: "acct-1", shareHistory: true)

        _ = try await fixture.manager.adopt(accountId: "acct-1", label: "Work", shareHistory: false)

        #expect(try await fixture.vault.codeProfile(accountId: "acct-1")?.sharedLinks == [])
    }

    @Test func aConfigDirStoredUnderAnotherSpellingIsInUse() async throws {
        let fixture = try ProfileFixture()
        let dir = try fixture.signedInProfile("acct-1", accountUuid: "u9")
        try await fixture.vault.save(Account(
            id: "other", label: "Other", color: nil, email: nil, accountUuid: "u0", orgUuid: nil, orgName: nil,
            plan: nil, owner: .switchboard, orcaAccountId: nil, removedInOrca: false,
            createdAt: fixture.clock.now(), updatedAt: fixture.clock.now(), orcaSyncedAt: nil))
        try await fixture.vault.save(CodeProfile(accountId: "other", configDir: realPathOf(dir) + "/", sharedLinks: [],
                                                 shareHistory: false, status: .ready, lastVerifiedAt: nil))

        await #expect(throws: ProfileError.configDirInUse(accountId: "other")) {
            _ = try await fixture.manager.adopt(accountId: "acct-1", label: "Work", shareHistory: false)
        }
    }

    @Test func anAccountIdDifferingOnlyInCaseExists() async throws {
        let fixture = try ProfileFixture()
        try fixture.signedInProfile("acct-1")
        _ = try await fixture.manager.adopt(accountId: "acct-1", label: "Work", shareHistory: false)

        await #expect(throws: ProfileError.accountExists) {
            _ = try await fixture.manager.adopt(accountId: "ACCT-1", label: "Again", shareHistory: false)
        }
    }
}

@Suite struct ProfileIdentityFileTests {
    @Test func aFifoIsUnknownAndDoesNotBlock() throws {
        let home = try TempHome()
        let dir = home.url.appendingPathComponent("p", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        #expect(mkfifo(dir.appendingPathComponent(".claude.json").path, 0o600) == 0)

        #expect(ProfileIdentityReader.read(configDir: dir) == .unknown)
    }
}
