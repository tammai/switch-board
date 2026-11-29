import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct OrcaUsageTests {
    static let idA = OrcaAccountListTests.idA
    static let idB = OrcaAccountListTests.idB
    static let now = Date(timeIntervalSince1970: 1_795_960_000)

    static func readings(_ edit: (inout [String: Any]) -> Void = { _ in }) throws
        -> [OrcaUsageOwner: OrcaUsageReading] {
        let list = try SyncHarness.list("account-list.json", edit)
        return Dictionary(OrcaUsageSource.readings(from: list, now: now).map { ($0.owner, $0) },
                          uniquingKeysWith: { first, _ in first })
    }

    static func ms(_ value: Double) -> Date { Date(timeIntervalSince1970: value / 1000) }

    @Test func systemDefaultComesFromTheClaudeBlockByProvenance() throws {
        let reading = try #require(try Self.readings()[.systemDefault])
        let snapshot = reading.snapshot
        #expect(snapshot.source == .orca)
        #expect(snapshot.status == .fresh)
        #expect(snapshot.fiveHourPct == 42)
        #expect(snapshot.fiveHourResetsAt == Self.ms(1_795_961_400_191))
        #expect(snapshot.sevenDayPct == 16)
        #expect(snapshot.sevenDayResetsAt == Self.ms(1_796_518_800_191))
        #expect(snapshot.scopedWeekly == [ScopedWeeklyUsage(model: "fable", pct: 0,
                                                            resetsAt: Self.ms(1_796_518_800_000))])
        #expect(snapshot.extraUsage == nil)
        #expect(snapshot.fetchedAt == Self.ms(1_795_955_358_772))
        #expect(reading.plan == "team")
        #expect(snapshot.raw?.contains("live-session") == true)
    }

    @Test func aHealthyInactiveAccountIsFresh() throws {
        let snapshot = try #require(try Self.readings()[.orca(Self.idB)]).snapshot
        #expect(snapshot.status == .fresh)
        #expect(snapshot.fiveHourPct == 42)
        #expect(snapshot.fetchedAt == Self.ms(1_795_955_348_956))
    }

    @Test func staleTokenIsUnknownWithNoNumbers() throws {
        let reading = try #require(try Self.readings()[.orca(Self.idA)])
        #expect(reading.snapshot.status == .unknown)
        #expect(reading.snapshot.fiveHourPct == nil)
        #expect(reading.snapshot.sevenDayPct == nil)
        #expect(reading.snapshot.scopedWeekly == nil)
        #expect(reading.plan == "pro")
    }

    @Test func anErrorWithoutStaleTokenIsStaleWithOrcasNumbers() throws {
        let readings = try Self.readings {
            var inactive = $0[path: ["result", "rateLimits", "inactiveClaudeAccounts"]] as? [[String: Any]] ?? []
            inactive[0][path: ["rateLimits", "usageMetadata", "failureKind"]] = nil
            $0[path: ["result", "rateLimits", "inactiveClaudeAccounts"]] = inactive
        }
        let snapshot = try #require(readings[.orca(Self.idA)]).snapshot
        #expect(snapshot.status == .stale)
        #expect(snapshot.fiveHourPct == nil) // session is null: unknown, not 0
        #expect(snapshot.sevenDayPct == 27)
    }

    @Test func anUnknownStatusIsUnknownWithNoNumbers() throws {
        let readings = try Self.readings { $0[path: ["result", "rateLimits", "claude", "status"]] = "paused" }
        let snapshot = try #require(readings[.systemDefault]).snapshot
        #expect(snapshot.status == .unknown)
        #expect(snapshot.fiveHourPct == nil)
    }

    @Test func aPercentageOutOfRangeIsUnknownNotClamped() throws {
        let readings = try Self.readings {
            $0[path: ["result", "rateLimits", "claude", "session", "usedPercent"]] = 140
        }
        let snapshot = try #require(readings[.systemDefault]).snapshot
        #expect(snapshot.fiveHourPct == nil)
        #expect(snapshot.sevenDayPct == 16)
    }

    @Test func secondsAndISOTimesAreNormalised() throws {
        let readings = try Self.readings {
            $0[path: ["result", "rateLimits", "claude", "session", "resetsAt"]] = 1_795_961_400
            $0[path: ["result", "rateLimits", "claude", "weekly", "resetsAt"]] = "2026-11-30T08:00:00Z"
        }
        let snapshot = try #require(readings[.systemDefault]).snapshot
        #expect(snapshot.fiveHourResetsAt == Date(timeIntervalSince1970: 1_795_961_400))
        #expect(snapshot.sevenDayResetsAt == ISO8601DateFormatter().date(from: "2026-11-30T08:00:00Z"))
    }

    @Test func extraUsageIsKeptAsJSONWhenReported() throws {
        let readings = try Self.readings {
            $0[path: ["result", "rateLimits", "claude", "extraUsage"]] = ["usedCredits": 3]
        }
        let extra = try #require(readings[.systemDefault]?.snapshot.extraUsage)
        #expect(extra.contains("usedCredits"))
    }

    @Test func aBlockWhoseProvenanceNamesAnotherAccountIsNotUsed() throws {
        let readings = try Self.readings {
            var inactive = $0[path: ["result", "rateLimits", "inactiveClaudeAccounts"]] as? [[String: Any]] ?? []
            inactive[1][path: ["rateLimits", "usageMetadata", "authProvenance"]] = "profile:\(Self.idA)"
            $0[path: ["result", "rateLimits", "inactiveClaudeAccounts"]] = inactive
        }
        #expect(readings[.orca(Self.idB)] == nil)
    }

    @Test func theClaudeBlockWithAnUnknownProvenanceIsNotUsed() throws {
        let readings = try Self.readings {
            $0[path: ["result", "rateLimits", "claude", "usageMetadata", "authProvenance"]] = nil
        }
        #expect(readings[.systemDefault] == nil)
        #expect(readings.count == 2)
    }

    @Test func twoBlocksForOneAccountAreBothDropped() throws {
        let readings = try Self.readings {
            $0[path: ["result", "rateLimits", "claude", "usageMetadata", "authProvenance"]] = "profile:\(Self.idB)"
        }
        #expect(readings[.orca(Self.idB)] == nil)
        #expect(readings[.orca(Self.idA)] != nil)
    }

    @Test func anUnparsableInactiveBlockIsUnknown() throws {
        let readings = try Self.readings {
            var inactive = $0[path: ["result", "rateLimits", "inactiveClaudeAccounts"]] as? [[String: Any]] ?? []
            inactive[1][path: ["rateLimits", "session"]] = "42%"
            $0[path: ["result", "rateLimits", "inactiveClaudeAccounts"]] = inactive
        }
        let snapshot = try #require(readings[.orca(Self.idB)]).snapshot
        #expect(snapshot.status == .unknown)
        #expect(snapshot.fiveHourPct == nil)
        #expect(snapshot.fetchedAt == Self.now)
    }

    @Test func syncStoresUsageAndPlanOnceAndNeverMarksSignIn() async throws {
        let harness = try SyncHarness()
        let first = await harness.sync.apply(try SyncHarness.list())
        let staleAccount = try #require(try await harness.account(orcaId: Self.idA))
        let healthy = try #require(try await harness.account(orcaId: Self.idB))
        #expect(first.contains(.usageUpdated(Account.systemId)))
        #expect(first.contains(.usageUpdated(healthy.id)))
        #expect(try await harness.vault.latestUsage(accountId: staleAccount.id)?.status == .unknown)
        #expect(try await harness.vault.codeProfile(accountId: staleAccount.id)?.status == .ready)
        #expect(staleAccount.plan == "pro")
        #expect(try await harness.vault.account(id: Account.systemId)?.plan == "team")

        let second = await harness.sync.apply(try SyncHarness.list())
        #expect(second.isEmpty)
        let since = Date(timeIntervalSince1970: 0)
        #expect(try await harness.vault.usageHistory(accountId: healthy.id, since: since).count == 1)
        #expect(try await harness.vault.usageHistory(accountId: Account.systemId, since: since).count == 1)
    }

    @Test func aNewerReadingIsStoredAgain() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try SyncHarness.list())
        let changes = await harness.sync.apply(try SyncHarness.list {
            $0[path: ["result", "rateLimits", "claude", "updatedAt"]] = 1_795_955_999_000
        })
        #expect(changes == [.usageUpdated(Account.systemId)])
        let history = try await harness.vault.usageHistory(accountId: Account.systemId,
                                                           since: Date(timeIntervalSince1970: 0))
        #expect(history.count == 2)
    }
}
