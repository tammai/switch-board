import Foundation
import Testing
@testable import SwitchboardShared

// Contract A5.1, A5.2: what the account rows and the menu bar icon show.
@Suite struct PresentationTests {
    private let utc = TimeZone(identifier: "UTC")!
    /// 2025-11-29 07:06:40 UTC.
    private let now = usageEpoch

    private func account(_ id: String, label: String, owner: AccountOwner, plan: String? = "max_5x") -> Account {
        Account(id: id, label: label, color: "#3B82F6", email: nil, accountUuid: nil, orgUuid: nil, orgName: nil,
                plan: plan, owner: owner, orcaAccountId: owner == .orca ? "o1" : nil, removedInOrca: false,
                createdAt: now, updatedAt: now, orcaSyncedAt: nil)
    }

    private func snapshot(five: Double?, seven: Double?, status: UsageStatus = .fresh,
                          fetchedAt: Date? = nil) -> UsageSnapshot {
        UsageSnapshot(id: nil, accountId: "acc", source: .orca, fiveHourPct: five, sevenDayPct: seven,
                      scopedWeekly: nil, extraUsage: nil,
                      fiveHourResetsAt: now.addingTimeInterval(3 * 3_600 + 53 * 60 + 20),
                      sevenDayResetsAt: now.addingTimeInterval(4 * 86_400), fetchedAt: fetchedAt ?? now,
                      status: status, raw: nil)
    }

    @Test func barLevelsFollowTheThresholds() {
        let levels = [0.0, 59.9, 60, 84.9, 85, 100].map {
            UsageBar.make(pct: $0, resetsAt: nil, status: .fresh, fetchedAt: now, now: now, timeZone: utc).level
        }
        #expect(levels == [.normal, .normal, .warning, .warning, .critical, .critical])
    }

    @Test func barTextShowsPercentResetStaleAndUnknown() {
        let reset = now.addingTimeInterval(3 * 3_600 + 53 * 60 + 20) // 11:00 UTC
        let fresh = UsageBar.make(pct: 72.4, resetsAt: reset, status: .fresh, fetchedAt: now, now: now, timeZone: utc)
        #expect(fresh.text == "72 % · resets 11:00")
        #expect(abs((fresh.fraction ?? 0) - 0.724) < 1e-9)

        let later = UsageBar.make(pct: 41, resetsAt: now.addingTimeInterval(4 * 86_400), status: .fresh,
                                  fetchedAt: now, now: now, timeZone: utc)
        #expect(later.text == "41 % · resets Wed 07:06")

        let stale = UsageBar.make(pct: 72, resetsAt: reset, status: .stale, fetchedAt: now.addingTimeInterval(-7_200),
                                  now: now, timeZone: utc)
        #expect(stale.text == "72 % · as of 05:06")
        #expect(stale.isStale)

        let unknown = UsageBar.make(pct: nil, resetsAt: nil, status: .unknown, fetchedAt: now, now: now,
                                    timeZone: utc)
        #expect(unknown.text == "unknown")
        #expect(unknown.fraction == nil)
        #expect(unknown.level == nil)
    }

    @Test func anOrcaRowReadsAsTheAccessibilityLabelSays() {
        let row = AccountRow.make(account: account("acc", label: "Work", owner: .orca), profileStatus: .ready,
                                  usage: snapshot(five: 72, seven: 41), isActive: true, now: now, timeZone: utc)

        #expect(row.ownerText == "Orca")
        #expect(row.planText == "Max 5x")
        #expect(row.fiveHour.text == "72 % · resets 11:00")
        #expect(row.isActive)
        #expect(row.statusText == nil)
        #expect(row.tint == .blue)
        #expect(row.accessibilityLabel
                == "Work, Orca account, Max 5x, 72 percent of 5-hour limit, resets 11:00, active in Code")
    }

    @Test func statusTextsForMissingProfilesAndSignIn() {
        let missing = AccountRow.make(account: account("a", label: "A", owner: .switchboard), profileStatus: .missing,
                                      usage: nil, isActive: false, now: now, timeZone: utc)
        #expect(missing.statusText == "Profile missing — sign in again or remove")
        #expect(missing.fiveHour.text == "unknown")

        let signIn = AccountRow.make(account: account("b", label: "B", owner: .switchboard),
                                     profileStatus: .needsSignIn, usage: nil, isActive: false, now: now,
                                     timeZone: utc)
        #expect(signIn.statusText == "Sign in again")

        let orca = AccountRow.make(account: account("c", label: "C", owner: .orca), profileStatus: .needsSignIn,
                                   usage: nil, isActive: false, now: now, timeZone: utc)
        #expect(orca.statusText == "Sign in again in Orca")

        let system = AccountRow.make(account: account(Account.systemId, label: "System default", owner: .system,
                                                      plan: nil),
                                     profileStatus: nil, usage: nil, isActive: false, now: now, timeZone: utc)
        #expect(system.ownerText == "System")
        #expect(system.tint == .gray)
        #expect(system.planText == nil)
    }

    @Test func plansReadAsWords() {
        #expect(PlanText.display("max_5x") == "Max 5x")
        #expect(PlanText.display("max_20x") == "Max 20x")
        #expect(PlanText.display("pro") == "Pro")
        #expect(PlanText.display(nil) == nil)
    }

    @Test func theMenuBarIconShowsInitialsRingAndNeedsYouCount() {
        let work = account("acc", label: "Work Account", owner: .switchboard)
        var needsYou = makeSession("s1", state: .needsYou)
        needsYou.accountId = "acc"
        let sessions = [needsYou, makeSession("s2", state: .working), makeSession("s3", state: .needsYou)]

        let icon = MenuBarIconState.make(active: work, usage: snapshot(five: 86, seven: 10), sessions: sessions)
        #expect(icon.initials == "WA")
        #expect(icon.ringFraction == 0.86)
        #expect(icon.isCritical)
        #expect(icon.needsYouCount == 2)

        let calm = MenuBarIconState.make(active: work, usage: snapshot(five: 84, seven: 10), sessions: [])
        #expect(!calm.isCritical)

        let system = MenuBarIconState.make(active: nil, usage: nil, sessions: [])
        #expect(system.initials == "S")
        #expect(system.ringFraction == nil)
        #expect(!system.isCritical)
    }
}
