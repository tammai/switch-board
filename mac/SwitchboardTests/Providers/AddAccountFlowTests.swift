import Foundation
import Testing
@testable import SwitchboardShared

/// Records terminal opens and answers identity reads from the profile on disk (as Claude Code leaves it).
final class FakeAddAccountSteps: AddAccountSteps, @unchecked Sendable {
    let opened = LockedBox<[URL]>([])
    let failOpen = LockedBox(false)

    struct OpenFailed: Error {}

    func openSignInTerminal(configDir: URL) async throws {
        if failOpen.value { throw OpenFailed() }
        opened.mutate { $0.append(configDir) }
    }

    func readIdentity(configDir: URL) async -> IdentityReading {
        ProfileIdentityReader.read(configDir: configDir)
    }
}

@Suite struct AddAccountFlowTests {
    struct Fixture {
        let harness: ProviderHarness
        let steps = FakeAddAccountSteps()
        let flow: AddAccountFlow

        init() throws {
            harness = try ProviderHarness()
            flow = AddAccountFlow(root: harness.home.root, vault: harness.vault, profiles: harness.profiles,
                                  steps: steps, makeAccountId: { "new-acct" })
        }

        var home: URL { harness.home.root.profilesDir.appendingPathComponent("new-acct/home", isDirectory: true) }
    }

    @Test func startCreatesTheProfileSharesTheSetupAndOpensTheTerminal() async throws {
        let fixture = try Fixture()
        try fixture.harness.home.write("{}", to: ".claude/settings.json")
        let phase = await fixture.flow.start(label: "Work")
        #expect(phase == .waitingForSignIn(accountId: "new-acct", configDir: fixture.home))
        var isDir: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: fixture.home.path, isDirectory: &isDir) && isDir.boolValue)
        let link = try FileManager.default.destinationOfSymbolicLink(
            atPath: fixture.home.appendingPathComponent("settings.json").path)
        #expect(link == fixture.harness.home.root.claudeDefaultDir.appendingPathComponent("settings.json").path)
        #expect(fixture.steps.opened.value.map(\.path) == [fixture.home.path])
    }

    @Test func startWhileWaitingChangesNothing() async throws {
        let fixture = try Fixture()
        let first = await fixture.flow.start(label: "Work")
        #expect(await fixture.flow.start(label: "Other") == first)
        #expect(fixture.steps.opened.value.count == 1)
    }

    @Test func checkingBeforeSignInKeepsWaiting() async throws {
        let fixture = try Fixture()
        let waiting = await fixture.flow.start(label: "Work")
        #expect(await fixture.flow.check() == waiting)
        try Data("{\"oauthAccount\":".utf8).write(to: fixture.home.appendingPathComponent(".claude.json"))
        #expect(await fixture.flow.check() == waiting)
        try fixture.harness.signIn(fixture.home, accountUuid: "u-new", email: "new@example.com",
                                   withCredentials: false)
        #expect(await fixture.flow.check() == waiting)
        #expect(try await fixture.harness.vault.account(id: "new-acct") == nil)
    }

    @Test func afterSignInTheAccountIsAdded() async throws {
        let fixture = try Fixture()
        _ = await fixture.flow.start(label: "Work")
        try fixture.harness.signIn(fixture.home, accountUuid: "u-new", orgUuid: "o-1", email: "new@example.com")
        let phase = await fixture.flow.check()
        let stored = try #require(try await fixture.harness.vault.account(id: "new-acct"))
        #expect(phase == .added(stored))
        #expect(stored.owner == .switchboard)
        #expect(stored.label == "Work")
        #expect(stored.accountUuid == "u-new")
        #expect(try await fixture.harness.vault.codeProfile(accountId: "new-acct")?.configDir == fixture.home.path)
    }

    @Test func anEmptyLabelBecomesTheEmail() async throws {
        let fixture = try Fixture()
        _ = await fixture.flow.start(label: "")
        try fixture.harness.signIn(fixture.home, accountUuid: "u-new", email: "new@example.com")
        guard case .added(let account) = await fixture.flow.check() else {
            Issue.record("not added")
            return
        }
        #expect(account.label == "new@example.com")
    }

    @Test func aDuplicateLoginIsRefusedNamingTheExistingAccount() async throws {
        let fixture = try Fixture()
        try await fixture.harness.addSwitchboardAccount("acct-old", accountUuid: "u-same", orgUuid: "o-1")
        _ = await fixture.flow.start(label: "Again")
        try fixture.harness.signIn(fixture.home, accountUuid: "u-same", orgUuid: "o-1", email: "x@example.com")
        #expect(await fixture.flow.check() == .refused(existingAccountId: "acct-old"))
        #expect(try await fixture.harness.vault.account(id: "new-acct") == nil)
        #expect(FileManager.default.fileExists(atPath: fixture.home.path))
    }

    @Test func cancellingLeavesTheFolderAndStoresNothing() async throws {
        let fixture = try Fixture()
        _ = await fixture.flow.start(label: "Work")
        #expect(await fixture.flow.cancel() == .cancelled)
        #expect(FileManager.default.fileExists(atPath: fixture.home.path))
        try fixture.harness.signIn(fixture.home, accountUuid: "u-new", email: "new@example.com")
        #expect(await fixture.flow.check() == .cancelled)
        #expect(try await fixture.harness.vault.account(id: "new-acct") == nil)
    }

    @Test func aTerminalThatCantOpenFailsTheFlowAndKeepsTheFolder() async throws {
        let fixture = try Fixture()
        fixture.steps.failOpen.mutate { $0 = true }
        #expect(await fixture.flow.start(label: "Work") == .failed(.terminal))
        #expect(FileManager.default.fileExists(atPath: fixture.home.path))
    }

    @Test func aProfileFolderThatCantBeCreatedFailsTheFlow() async throws {
        let fixture = try Fixture()
        try FileManager.default.createDirectory(at: fixture.harness.home.root.appSupportDir,
                                                withIntermediateDirectories: true)
        try Data().write(to: fixture.harness.home.root.profilesDir)
        #expect(await fixture.flow.start(label: "Work") == .failed(.profileFolder))
        #expect(fixture.steps.opened.value.isEmpty)
    }

    @Test func aFinishedFlowCanStartAgain() async throws {
        let fixture = try Fixture()
        _ = await fixture.flow.start(label: "Work")
        _ = await fixture.flow.cancel()
        let ids = LockedBox(["second"])
        let flow = AddAccountFlow(root: fixture.harness.home.root, vault: fixture.harness.vault,
                                  profiles: fixture.harness.profiles, steps: fixture.steps,
                                  makeAccountId: { ids.value[0] })
        _ = await flow.start(label: "A")
        _ = await flow.cancel()
        guard case .waitingForSignIn(let id, _) = await flow.start(label: "B") else {
            Issue.record("not restarted")
            return
        }
        #expect(id == "second")
    }
}
