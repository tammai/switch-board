import Foundation

/// A usage bar's colour band (DESIGN.md §4): green, orange, red.
public enum UsageLevel: Sendable, Equatable {
    case normal, warning, critical

    init(pct: Double) {
        self = pct >= 85 ? .critical : pct >= 60 ? .warning : .normal
    }
}

/// One usage bar: its fill, band and the text always shown beside it (contract A5.1).
public struct UsageBar: Sendable, Equatable {
    /// 0–1; nil without a figure.
    public var fraction: Double?
    public var level: UsageLevel?
    public var text: String
    public var isStale: Bool

    // A value built from one reading's fields; grouping them would only move the same six values into a struct.
    // swiftlint:disable:next function_parameter_count
    static func make(pct: Double?, resetsAt: Date?, status: UsageStatus, fetchedAt: Date, now: Date,
                     timeZone: TimeZone) -> UsageBar {
        guard let pct else { return UsageBar(fraction: nil, level: nil, text: "unknown", isStale: false) }
        let clamped = min(max(pct, 0), 100)
        var text = "\(Int(clamped.rounded())) %"
        let stale = status == .stale
        if stale {
            text += " · as of " + TimeText.clock(fetchedAt, timeZone: timeZone)
        } else if let resetsAt {
            text += " · resets " + TimeText.moment(resetsAt, now: now, timeZone: timeZone)
        }
        return UsageBar(fraction: clamped / 100, level: UsageLevel(pct: clamped), text: text, isStale: stale)
    }
}

/// Times as the popover writes them.
enum TimeText {
    /// `11:00`.
    static func clock(_ date: Date, timeZone: TimeZone) -> String {
        formatter("HH:mm", timeZone).string(from: date)
    }

    /// `11:00`, or `Wed 11:00` when more than a day away.
    static func moment(_ date: Date, now: Date, timeZone: TimeZone) -> String {
        date.timeIntervalSince(now) > 86_400 ? formatter("EEE HH:mm", timeZone).string(from: date)
            : clock(date, timeZone: timeZone)
    }

    private static func formatter(_ format: String, _ timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter
    }
}

/// The eight identity colours DESIGN.md §4 allows; the app maps each to its system colour.
public enum AccountTint: String, Sendable, CaseIterable {
    case orange, blue, purple, teal, pink, indigo, brown, gray

    /// The tint closest to a stored hex colour by hue family; gray when unknown.
    init(hex: String?) {
        let known: [String: AccountTint] = [
            "#F97316": .orange, "#3B82F6": .blue, "#A855F7": .purple, "#14B8A6": .teal,
            "#EC4899": .pink, "#6366F1": .indigo, "#92400E": .brown, "#6B7280": .gray
        ]
        self = hex.flatMap { known[$0.uppercased()] } ?? .gray
    }
}

/// Plan names as words: `max_5x` → `Max 5x`.
enum PlanText {
    static func display(_ plan: String?) -> String? {
        guard let plan, !plan.isEmpty else { return nil }
        let words = plan.split(separator: "_").map(String.init)
        guard let first = words.first else { return nil }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + words.dropFirst()).joined(separator: " ")
    }
}

/// One row of the Accounts tab (contract A5.1).
public struct AccountRow: Sendable, Identifiable, Equatable {
    public var id: String
    public var label: String
    public var tint: AccountTint
    /// `System`, `Switchboard` or `Orca`.
    public var ownerText: String
    public var isSystem: Bool
    public var isOrca: Bool
    public var planText: String?
    public var fiveHour: UsageBar
    public var weekly: UsageBar
    /// Where the figures came from, for the row's tooltip.
    public var sourceText: String?
    public var statusText: String?
    public var isActive: Bool
    public var accessibilityLabel: String
    /// *Switch Code* is offered: not while the profile folder is missing (contract K1.1 would refuse it).
    public var canSwitch: Bool

    // swiftlint:disable:next function_parameter_count
    static func make(account: Account, profileStatus: ProfileStatus?, usage: UsageSnapshot?, isActive: Bool,
                     now: Date, timeZone: TimeZone) -> AccountRow {
        let owner = switch account.owner {
        case .system: "System"
        case .switchboard: "Switchboard"
        case .orca: "Orca"
        }
        let status = usage?.status ?? .unknown
        let fetchedAt = usage?.fetchedAt ?? now
        let fiveHour = UsageBar.make(pct: usage?.fiveHourPct, resetsAt: usage?.fiveHourResetsAt, status: status,
                                     fetchedAt: fetchedAt, now: now, timeZone: timeZone)
        let weekly = UsageBar.make(pct: usage?.sevenDayPct, resetsAt: usage?.sevenDayResetsAt, status: status,
                                   fetchedAt: fetchedAt, now: now, timeZone: timeZone)
        let statusText = statusText(profileStatus, owner: account.owner)
        let plan = PlanText.display(account.plan)
        var spoken = [account.label, "\(owner) account"] + [plan].compactMap { $0 }
        spoken.append(spokenFiveHour(usage, now: now, timeZone: timeZone))
        spoken += [statusText].compactMap { $0 } + (isActive ? ["active"] : [])
        return AccountRow(id: account.id, label: account.label,
                          tint: account.owner == .system ? .gray : AccountTint(hex: account.color),
                          ownerText: owner, isSystem: account.owner == .system, isOrca: account.owner == .orca,
                          planText: plan, fiveHour: fiveHour, weekly: weekly, sourceText: usage.map(Self.source),
                          statusText: statusText, isActive: isActive,
                          accessibilityLabel: spoken.joined(separator: ", "), canSwitch: profileStatus != .missing)
    }

    private static func statusText(_ status: ProfileStatus?, owner: AccountOwner) -> String? {
        switch status {
        case .missing: "Profile missing — sign in again or remove"
        case .needsSignIn: owner == .orca ? "Sign in again in Orca" : "Sign in again"
        case .ready, nil: nil
        }
    }

    private static func spokenFiveHour(_ usage: UsageSnapshot?, now: Date, timeZone: TimeZone) -> String {
        guard let pct = usage?.fiveHourPct else { return "5-hour usage unknown" }
        var text = "\(Int(min(max(pct, 0), 100).rounded())) percent of 5-hour limit"
        if usage?.status != .stale, let reset = usage?.fiveHourResetsAt {
            text += ", resets " + TimeText.moment(reset, now: now, timeZone: timeZone)
        }
        return text
    }

    private static func source(_ snapshot: UsageSnapshot) -> String {
        switch snapshot.source {
        case .orca: "From Orca"
        case .statusline: "From Claude Code's statusLine"
        case .endpoint: "From the usage endpoint"
        case .desktopToken: "From Claude Desktop"
        }
    }
}

/// What the menu bar icon draws (contract A5.2, DESIGN.md §5).
public struct MenuBarIconState: Sendable, Equatable {
    public var initials: String
    /// The 5-hour fraction; nil without a figure.
    public var ringFraction: Double?
    /// The only state that may use red.
    public var isCritical: Bool
    public var needsYouCount: Int

    static func make(active: Account?, usage: UsageSnapshot?, sessions: [RunningSession]) -> MenuBarIconState {
        let initials: String
        if let active, active.id != Account.systemId {
            let letters = active.label.split(whereSeparator: { $0.isWhitespace }).prefix(2).compactMap(\.first)
            initials = letters.isEmpty ? "?" : String(letters).uppercased()
        } else {
            initials = "S"
        }
        let pct = usage?.fiveHourPct.map { min(max($0, 0), 100) }
        return MenuBarIconState(initials: initials, ringFraction: pct.map { $0 / 100 },
                                isCritical: (pct ?? 0) >= 85,
                                needsYouCount: sessions.filter { $0.state == .needsYou }.count)
    }
}

/// One line of the Activity tab (contract A5.3).
public struct ActivityRow: Sendable, Identifiable, Equatable {
    public var id: String
    public var text: String
    public var succeeded: Bool
    public var time: String

    static func make(_ event: SwitchEvent, labels: [String: String], timeZone: TimeZone) -> ActivityRow {
        let from = event.fromAccountId.map { labels[$0] ?? $0 } ?? "—"
        let target = labels[event.toAccountId] ?? event.toAccountId
        var text = "\(from) → \(target) · " + (event.via == .orca ? "via Orca" : "natively")
        if event.result == .failed { text += " · failed: " + (event.error ?? "unknown error") }
        return ActivityRow(id: event.id, text: text, succeeded: event.result != .failed,
                           time: TimeText.clock(event.occurredAt, timeZone: timeZone))
    }
}

/// One row of the Sessions tab until F9's dashboard replaces it.
public struct SessionRow: Sendable, Identifiable, Equatable {
    public var id: String
    public var folder: String
    public var accountLabel: String
    public var state: SessionState
    public var stateText: String
    public var placeText: String

    static func make(_ session: RunningSession, labels: [String: String]) -> SessionRow {
        let folder = session.cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Unknown folder"
        let account = session.accountId.flatMap { labels[$0] } ?? "Unknown account"
        return SessionRow(id: session.id, folder: folder, accountLabel: account, state: session.state,
                          stateText: text(session.state), placeText: text(session.place))
    }

    private static func text(_ state: SessionState) -> String {
        switch state {
        case .working: "Working"
        case .idle: "Idle"
        case .needsYou: "Needs you"
        case .endedUnexpectedly: "Ended unexpectedly"
        case .unknown: "Unknown"
        }
    }

    private static func text(_ place: SessionPlace) -> String {
        switch place {
        case .terminal: "Terminal"
        case .iterm: "iTerm2"
        case .vscode: "VS Code"
        case .orca: "Orca"
        case .other: "Other"
        case .unknown: "Unknown"
        }
    }
}

/// One account's line on the Usage tab: its stored 7-day figures and upcoming resets.
public struct UsageSummary: Sendable, Identifiable, Equatable {
    public struct Point: Sendable, Equatable {
        public var date: Date
        public var pct: Double
    }

    public var id: String
    public var label: String
    public var points: [Point]
    public var resets: [String]
}

/// An opt-in integration's toggle in Settings.
public struct IntegrationToggle: Sendable, Identifiable, Equatable {
    public var id: IntegrationName { name }
    public var name: IntegrationName
    public var title: String
    public var isOn: Bool
    /// Why the last change was refused, or what needs attention.
    public var message: String?

    static func title(_ name: IntegrationName) -> String {
        switch name {
        case .shell: "Shell integration (zsh, bash, fish)"
        case .vscode: "VS Code environment"
        case .statusline: "statusLine usage feed"
        case .hooks: "Session hooks"
        }
    }
}
