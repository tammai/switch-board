import Foundation
import Testing
@testable import SwitchboardShared

private let epoch = Date(timeIntervalSince1970: 1_764_400_000)
private let oauthToken = ["sk", "ant", "oat01", String(repeating: "Ab3x", count: 12)].joined(separator: "-")

@Suite struct VaultFreeTextTests {
    @Test func aSwitchErrorMentioningATokenIsStoredRedacted() async throws {
        let vault = try Vault.inMemory()
        let event = SwitchEvent(id: "ev-1", occurredAt: epoch, surface: .code, via: .native, fromAccountId: nil,
                                toAccountId: Account.systemId, result: .failed, restarted: 0, keptRunning: 0,
                                error: "orca said 401 for \(oauthToken); password: required")
        try await vault.append(event)
        let stored = try #require(try await vault.recentSwitchEvents().first)
        let error = try #require(stored.error)
        #expect(!error.contains(oauthToken))
        #expect(error.hasPrefix("orca said 401 for <redacted>"))
    }

    @Test func aSwitchErrorHoldingEscapedJSONWithASecretIsStoredAndReadBack() async throws {
        let vault = try Vault.inMemory()
        let error = "{\"error\":\"failed\\nABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789abc\",\"token\":\"k9v8u7t6s5\"}"
        try await vault.append(SwitchEvent(id: "ev-2", occurredAt: epoch, surface: .code, via: .orca,
                                           fromAccountId: nil, toAccountId: Account.systemId, result: .failed,
                                           restarted: 0, keptRunning: 0, error: error))
        let stored = try #require(try await vault.recentSwitchEvents().first?.error)
        #expect(!stored.contains("k9v8u7t6s5"))
        #expect(stored.hasSuffix("\"token\":\"<redacted>\""))
    }

    private func stored(raw: String?, extraUsage: String?) async throws -> UsageSnapshot {
        let vault = try Vault.inMemory()
        let snapshot = UsageSnapshot(id: nil, accountId: Account.systemId, source: .endpoint, fiveHourPct: 5,
                                     sevenDayPct: nil, scopedWeekly: nil, extraUsage: extraUsage,
                                     fiveHourResetsAt: nil, sevenDayResetsAt: nil, fetchedAt: epoch,
                                     status: .fresh, raw: raw)
        try await vault.append(snapshot)
        return try #require(try await vault.latestUsage(accountId: Account.systemId))
    }

    @Test func aJSONPayloadThatRedactionWouldBreakIsStoredAsAPlaceholderObject() async throws {
        let usage = try await stored(raw: "{\"accessToken\":\"\(oauthToken)\",\"five_hour\":{}}",
                                     extraUsage: "{\"apiKey\":\"abc\",\"credits\":3}")
        #expect(usage.raw == "{\"redacted\":true}")
        #expect(usage.extraUsage == "{\"redacted\":true}")
    }

    @Test func aJSONPayloadWithoutSecretsIsStoredUnchanged() async throws {
        let payload = "{\"five_hour\":{\"utilization\":42,\"resets_at\":\"2026-11-29T11:00:00Z\"},\"max_tokens\":5}"
        let usage = try await stored(raw: payload, extraUsage: "{\"credits\":3}")
        #expect(usage.raw == payload)
        #expect(usage.extraUsage == "{\"credits\":3}")
    }

    @Test func aJSONPayloadThatStaysValidAfterRedactionIsStoredRedacted() async throws {
        let payload = "{\n\"five_hour\": {},\n\"token\": \"abc\"\n}"
        let usage = try await stored(raw: payload, extraUsage: nil)
        #expect(usage.raw == "{\n\"five_hour\": {},\n\"token\": \"<redacted>\"\n}")
    }

    @Test func aRecordBreakingAStoreRuleIsRefusedAsInvalid() async throws {
        let vault = try Vault.inMemory()
        let snapshot = UsageSnapshot(id: nil, accountId: Account.systemId, source: .endpoint, fiveHourPct: 100.4,
                                     sevenDayPct: nil, scopedWeekly: nil, extraUsage: nil, fiveHourResetsAt: nil,
                                     sevenDayResetsAt: nil, fetchedAt: epoch, status: .fresh, raw: nil)
        await #expect(throws: VaultError.invalidRecord) { try await vault.append(snapshot) }
        let orphan = CodeProfile(accountId: "no-such-account", configDir: "/tmp/p", sharedLinks: [],
                                 shareHistory: true, status: .ready, lastVerifiedAt: nil)
        await #expect(throws: VaultError.invalidRecord) { try await vault.save(orphan) }
    }

    @Test func anUnopenableStoreReportsStorageFailed() throws {
        let home = try TempHome()
        let blocker = try home.write("not a folder", to: "Library")
        #expect(throws: VaultError.storageFailed) {
            _ = try Vault(databaseURL: blocker.appendingPathComponent("Switchboard/switchboard.db"))
        }
    }
}
