import Foundation
import Testing
@testable import SwitchboardShared

private let contractSchema = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // Core
    .deletingLastPathComponent() // SwitchboardTests
    .deletingLastPathComponent() // mac
    .deletingLastPathComponent() // repo
    .appendingPathComponent("contract/schema.sql")

private let epoch = Date(timeIntervalSince1970: 1_764_400_000)

private func account(_ id: String, uuid: String? = nil, org: String? = nil) -> Account {
    Account(id: id, label: "Label \(id)", color: "#F97316", email: "\(id)@example.com", accountUuid: uuid,
            orgUuid: org, orgName: org.map { "Org \($0)" }, plan: "max_5x", owner: .switchboard,
            orcaAccountId: nil, removedInOrca: false, createdAt: epoch, updatedAt: epoch, orcaSyncedAt: nil)
}

@Suite struct VaultSchemaTests {
    @Test func migratedSchemaMatchesContractSchemaSQL() async throws {
        let home = try TempHome()
        let vaultFile = home.root.databaseFile
        _ = try Vault(databaseURL: vaultFile)

        let contractFile = home.url.appendingPathComponent("contract.db")
        try SQLiteTestDB.exec(contractFile.path, String(contentsOf: contractSchema, encoding: .utf8))

        let migrated = try SQLiteTestDB.schema(vaultFile.path)
        #expect(!migrated.isEmpty)
        #expect(migrated == (try SQLiteTestDB.schema(contractFile.path)))
    }

    @Test func noColumnIsNamedForASecret() throws {
        let home = try TempHome()
        let contractFile = home.url.appendingPathComponent("contract.db")
        try SQLiteTestDB.exec(contractFile.path, String(contentsOf: contractSchema, encoding: .utf8))
        let tables = try SQLiteTestDB.query(contractFile.path,
                                            "SELECT name FROM sqlite_master WHERE type = 'table'")
            .compactMap { $0[0] }.filter { !$0.hasPrefix("sqlite_") }
        for table in tables {
            let columns = try SQLiteTestDB.query(contractFile.path, "PRAGMA table_info(\(table))").compactMap { $0[1] }
            for column in columns {
                #expect(column.range(of: "token|secret|password|credential", options: [.regularExpression,
                                                                                   .caseInsensitive]) == nil,
                        "\(table).\(column)")
            }
        }
    }

    @Test func systemDefaultExistsAndCannotBeDeleted() async throws {
        let home = try TempHome()
        let vault = try Vault(databaseURL: home.root.databaseFile)

        let system = try #require(try await vault.account(id: Account.systemId))
        #expect(system.label == "System default")
        #expect(system.owner == .system)

        #expect(throws: (any Error).self) {
            try SQLiteTestDB.exec(home.root.databaseFile.path, "DELETE FROM account WHERE id = 'system'")
        }
        #expect(try await vault.account(id: Account.systemId) != nil)
    }
}

@Suite struct VaultRecordTests {
    @Test func everyEntityRoundTripsThroughAReopenedFile() async throws {
        let home = try TempHome()
        let file = home.root.databaseFile
        let work = account("acc-1", uuid: "uuid-1", org: "org-1")
        let profile = CodeProfile(accountId: "acc-1", configDir: "/tmp/profiles/acc-1/home",
                                  sharedLinks: ["skills", "CLAUDE.md"], shareHistory: true, status: .needsSignIn,
                                  lastVerifiedAt: epoch)
        let desktop = DesktopLogin(accountId: "acc-1", snapshotPath: "/tmp/desktop/acc-1", status: .needsUpdate,
                                   lastVerifiedAt: nil)
        let active = ActiveState(surface: .code, accountId: "acc-1", since: epoch, changedBy: .widget)
        let usage = UsageSnapshot(id: nil, accountId: "acc-1", source: .statusline, fiveHourPct: 72.5,
                                  sevenDayPct: 41, scopedWeekly: [ScopedWeeklyUsage(model: "Opus", pct: 12,
                                                                                    resetsAt: epoch)],
                                  extraUsage: "{\"credits\":3}", fiveHourResetsAt: epoch.addingTimeInterval(3600),
                                  sevenDayResetsAt: nil, fetchedAt: epoch, status: .fresh, raw: "{\"five_hour\":{}}")
        let event = SwitchEvent(id: "ev-1", occurredAt: epoch, surface: .code, via: .orca,
                                fromAccountId: Account.systemId, toAccountId: "acc-1", result: .succeeded,
                                restarted: 2, keptRunning: 1, error: nil)
        let integration = Integration(name: .statusline, installed: true, files: ["/tmp/home/.claude/settings.json"],
                                      backupId: "20261129-091200-000", installedAt: epoch)
        var settings = AppSettings()
        settings.onSwitch = .ask
        settings.notifyThresholds = [70, 90]

        do {
            let vault = try Vault(databaseURL: file)
            try await vault.save(work)
            try await vault.save(profile)
            try await vault.save(desktop)
            try await vault.save(active)
            _ = try await vault.append(usage)
            try await vault.append(event)
            try await vault.save(integration)
            try await vault.save(settings)
        }

        let reopened = try Vault(databaseURL: file)
        #expect(try await reopened.account(id: "acc-1") == work)
        #expect(try await reopened.accounts().map(\.id).sorted() == ["acc-1", Account.systemId])
        #expect(try await reopened.codeProfile(accountId: "acc-1") == profile)
        #expect(try await reopened.codeProfiles() == [profile])
        #expect(try await reopened.desktopLogin(accountId: "acc-1") == desktop)
        #expect(try await reopened.activeState(.code) == active)
        #expect(try await reopened.activeState(.desktop) == nil)
        let storedUsage = try #require(try await reopened.latestUsage(accountId: "acc-1"))
        var expectedUsage = usage
        expectedUsage.id = storedUsage.id
        #expect(storedUsage == expectedUsage)
        #expect(try await reopened.usageHistory(accountId: "acc-1", since: epoch) == [expectedUsage])
        #expect(try await reopened.recentSwitchEvents(limit: 20) == [event])
        #expect(try await reopened.integration(.statusline) == integration)
        #expect(try await reopened.integration(.shell) == nil)
        #expect(try await reopened.settings() == settings)
    }

    @Test func hiddenAccountsAreListedOnlyOnRequest() async throws {
        let vault = try Vault.inMemory()
        var gone = account("acc-2")
        gone.removedInOrca = true
        try await vault.save(gone)
        #expect(try await vault.accounts().map(\.id) == [Account.systemId])
        #expect(try await vault.accounts(includingRemoved: true).map(\.id).sorted() == ["acc-2", Account.systemId])
    }

    @Test func refusesASecondAccountWithTheSameAccountAndOrganisation() async throws {
        let vault = try Vault.inMemory()
        try await vault.save(account("acc-1", uuid: "uuid-1", org: "org-1"))
        await #expect(throws: VaultError.duplicateAccount) {
            try await vault.save(account("acc-2", uuid: "uuid-1", org: "org-1"))
        }
        try await vault.save(account("acc-3", uuid: "uuid-1", org: "org-2"))
        try await vault.save(account("acc-4", uuid: "uuid-9"))
        await #expect(throws: VaultError.duplicateAccount) {
            try await vault.save(account("acc-5", uuid: "uuid-9"))
        }
    }

    @Test func savingAnExistingAccountUpdatesIt() async throws {
        let vault = try Vault.inMemory()
        var work = account("acc-1", uuid: "uuid-1", org: "org-1")
        try await vault.save(work)
        work.label = "Renamed"
        try await vault.save(work)
        #expect(try await vault.account(id: "acc-1")?.label == "Renamed")
    }
}

@Suite struct VaultSettingsTests {
    @Test func defaultsComeFromTheSchemaDocWhenNothingIsSaved() async throws {
        let settings = try await Vault.inMemory().settings()
        #expect(settings.useOrca)
        #expect(settings.showSessionTitles)
        #expect(!settings.sessionsPanelOnTop)
        #expect(settings.onSwitch == .keep)
        #expect(settings.restartMaxWaitSec == 120)
        #expect(settings.shareHistory)
        #expect(settings.notifyThresholds == [80, 95])
        #expect(settings.notifyOnOrcaSwitch)
        #expect(settings.orcaPollSec == 30)
        #expect(settings.endpointPollActiveMin == 5)
        #expect(settings.endpointPollInactiveMin == 30)
        #expect(settings.widgetPrivacy == .labelsOnly)
        #expect(!settings.launchAtLogin)
    }

    @Test func aMalformedStoredValueFallsBackToItsDefaultOnly() async throws {
        let home = try TempHome()
        let file = home.root.databaseFile
        var saved = AppSettings()
        saved.onSwitch = .restart
        saved.orcaPollSec = 60
        try await Vault(databaseURL: file).save(saved)

        try SQLiteTestDB.exec(file.path, "UPDATE settings SET value = '\"sometimes\"' WHERE key = 'on_switch'")
        try SQLiteTestDB.exec(file.path, "UPDATE settings SET value = 'not json' WHERE key = 'use_orca'")

        let loaded = try await Vault(databaseURL: file).settings()
        #expect(loaded.onSwitch == .keep)
        #expect(loaded.useOrca)
        #expect(loaded.orcaPollSec == 60)
    }
}
