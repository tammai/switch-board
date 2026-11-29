import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct CodeProviderSecretTests {
    @Test func noByteOfTheSecretReachesTheStoreOrTheLogs() async throws {
        let home = try TempHome()
        try FileManager.default.createDirectory(at: home.root.appSupportDir, withIntermediateDirectories: true)
        let harness = try ProviderHarness(orcaRunning: true, vault: try Vault(databaseURL: home.root.databaseFile),
                                          home: home)
        let steps = FakeAddAccountSteps()
        let flow = AddAccountFlow(root: home.root, vault: harness.vault, profiles: harness.profiles, steps: steps,
                                  makeAccountId: { "acct-new" })
        _ = await flow.start(label: "New")
        let newHome = home.root.profilesDir.appendingPathComponent("acct-new/home")
        try harness.signIn(newHome, accountUuid: "u-new", email: "new@example.com")
        guard case .added = await flow.check() else {
            Issue.record("not added")
            return
        }
        try await harness.listOrcaAccounts()
        let orcaId = try await harness.accountId(orcaId: ProviderHarness.idA)
        try harness.signIn(harness.orcaHome(ProviderHarness.idA), accountUuid: "u-a", email: "user2@example.com")

        try await harness.provider.switchTo(accountId: "acct-new", origin: .switchboard)
        try await harness.provider.switchTo(accountId: orcaId, origin: .widget)
        try await harness.provider.switchTo(accountId: Account.systemId, origin: .shortcut)
        _ = try await harness.provider.refreshStatus(accountId: "acct-new")
        _ = try await harness.provider.refreshStatus(accountId: orcaId)

        let secret = Data(String(repeating: "Zq9", count: 20).utf8)
        let files = try FileManager.default.contentsOfDirectory(at: home.root.appSupportDir,
                                                                includingPropertiesForKeys: nil)
        let dbFiles = files.filter { $0.lastPathComponent.hasPrefix("switchboard.db") }
        #expect(!dbFiles.isEmpty)
        for file in dbFiles {
            let bytes = try Data(contentsOf: file)
            #expect(bytes.range(of: secret) == nil)
            #expect(bytes.range(of: Data("sk-ant-".utf8)) == nil)
        }
        #expect(!harness.logs.lines.contains { $0.contains("Zq9Zq9") || $0.contains("sk-ant-") })
    }
}
