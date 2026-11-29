import Foundation
import Testing
@testable import SwitchboardShared

// Fake token-shaped strings, assembled at run time so no token literal sits in the source.
private let oauthToken = ["sk", "ant", "oat01", String(repeating: "Ab3x", count: 12)].joined(separator: "-")
private let opaqueToken = String(repeating: "Z9q2Lm7K", count: 6)
private let epoch = Date(timeIntervalSince1970: 1_764_400_000)

private func account(_ id: String, label: String = "Work", email: String? = nil) -> Account {
    Account(id: id, label: label, color: nil, email: email, accountUuid: nil, orgUuid: nil, orgName: nil,
            plan: nil, owner: .switchboard, orcaAccountId: nil, removedInOrca: false, createdAt: epoch,
            updatedAt: epoch, orcaSyncedAt: nil)
}

@Suite struct VaultSecretTests {
    @Test func everyEntityRefusesATokenInAnIdentityOrPathField() async throws {
        let vault = try Vault.inMemory()
        try await vault.save(account("acc-1"))

        await #expect(throws: VaultError.secretRejected) { try await vault.save(account("acc-2", label: oauthToken)) }
        await #expect(throws: VaultError.secretRejected) {
            try await vault.save(account("acc-3", email: "Bearer \(opaqueToken)"))
        }
        await #expect(throws: VaultError.secretRejected) {
            try await vault.save(CodeProfile(accountId: "acc-1", configDir: "/tmp/p", sharedLinks: [oauthToken],
                                             shareHistory: true, status: .ready, lastVerifiedAt: nil))
        }
        await #expect(throws: VaultError.secretRejected) {
            try await vault.save(DesktopLogin(accountId: "acc-1", snapshotPath: "/tmp/\(opaqueToken)",
                                              status: .ready, lastVerifiedAt: nil))
        }
        await #expect(throws: VaultError.secretRejected) {
            _ = try await vault.append(UsageSnapshot(id: nil, accountId: oauthToken, source: .endpoint,
                                                     fiveHourPct: 10, sevenDayPct: nil, scopedWeekly: nil,
                                                     extraUsage: nil, fiveHourResetsAt: nil, sevenDayResetsAt: nil,
                                                     fetchedAt: epoch, status: .fresh, raw: nil))
        }
        await #expect(throws: VaultError.secretRejected) {
            _ = try await vault.append(UsageSnapshot(id: nil, accountId: "acc-1", source: .endpoint,
                                                     fiveHourPct: 10, sevenDayPct: nil,
                                                     scopedWeekly: [ScopedWeeklyUsage(model: oauthToken, pct: 1,
                                                                                      resetsAt: nil)],
                                                     extraUsage: nil, fiveHourResetsAt: nil, sevenDayResetsAt: nil,
                                                     fetchedAt: epoch, status: .fresh, raw: nil))
        }
        await #expect(throws: VaultError.secretRejected) {
            try await vault.append(SwitchEvent(id: "ev-1", occurredAt: epoch, surface: .code, via: .native,
                                               fromAccountId: oauthToken, toAccountId: "acc-1", result: .failed,
                                               restarted: 0, keptRunning: 0, error: nil))
        }
        await #expect(throws: VaultError.secretRejected) {
            try await vault.save(Integration(name: .hooks, installed: true, files: [], backupId: opaqueToken,
                                             installedAt: nil))
        }
        await #expect(throws: VaultError.secretRejected) {
            try await vault.save(ActiveState(surface: .code, accountId: oauthToken, since: epoch, changedBy: .orca))
        }
    }

    @Test func databaseFilesHoldNoTokenAfterRefusedAndAcceptedWrites() async throws {
        let home = try TempHome()
        let file = home.root.databaseFile
        do {
            let vault = try Vault(databaseURL: file)
            try await vault.save(account("acc-1", email: "work@example.com"))
            _ = try? await vault.save(account("acc-2", label: oauthToken))
            _ = try? await vault.append(SwitchEvent(id: "ev-1", occurredAt: epoch, surface: .code, via: .native,
                                                    fromAccountId: nil, toAccountId: "acc-1", result: .failed,
                                                    restarted: 0, keptRunning: 0, error: opaqueToken))
            try await vault.append(SwitchEvent(id: "ev-2", occurredAt: epoch, surface: .code, via: .native,
                                               fromAccountId: nil, toAccountId: "acc-1", result: .succeeded,
                                               restarted: 0, keptRunning: 0, error: nil))
        }
        let folder = file.deletingLastPathComponent()
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix(file.lastPathComponent) }
        #expect(!names.isEmpty)
        for name in names {
            let bytes = try Data(contentsOf: folder.appendingPathComponent(name))
            #expect(bytes.range(of: Data(oauthToken.utf8)) == nil, "\(name)")
            #expect(bytes.range(of: Data(opaqueToken.utf8)) == nil, "\(name)")
        }
    }
}
