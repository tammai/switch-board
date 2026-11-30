import Foundation

/// What a notification button asks the app to do.
public enum NotificationAction: String, Sendable, Equatable, CaseIterable {
    case switchAccount = "switch"
    case restart, keep
}

/// One system notification, as text and actions only (DESIGN.md §5); the same `id` replaces the earlier one.
public struct AppNotification: Sendable, Equatable {
    public var id: String
    public var title: String
    public var body: String
    public var actions: [NotificationAction]
    public var actionTitles: [NotificationAction: String]
    /// What an action needs back (`accountId`, `switchId`); never a secret.
    public var payload: [String: String]
}

/// Shows notifications; the app's implementation is the system notification centre.
public protocol AppNotifier: Sendable {
    func post(_ notification: AppNotification) async
}

/// The text of every notification the app posts (contract A3).
enum AppNotifications {
    static let switchId = "switch"
    static let askId = "ask"

    /// A3.1: the switch summary.
    static func switched(to label: String, from previous: String?, report: SessionSwitchReport?) -> AppNotification {
        var title = "Switched to \(label)"
        let outcomes = report.map { Array($0.outcomes.values) } ?? []
        let restarted = outcomes.filter { $0 == .restarted }.count
        let busy = outcomes.filter { $0 == .stillBusy }.count
        let kept = outcomes.filter { $0 == .kept }.count
        if restarted > 0 { title += " · \(restarted) restarted" }
        if busy > 0 { title += " · \(busy) still running (busy)" }
        if kept > 0 { title += " · \(kept) still on \(previous ?? "the previous account")" }
        let body = report?.reloadVSCode == true ? "Reload VS Code to use \(label)" : ""
        return AppNotification(id: switchId, title: title, body: body, actions: [], actionTitles: [:], payload: [:])
    }

    /// A3.2: a switch that failed.
    static func switchFailed(to label: String, error: String) -> AppNotification {
        AppNotification(id: switchId, title: "Couldn't switch to \(label)", body: error, actions: [],
                        actionTitles: [:], payload: [:])
    }

    /// A7.3: a shortcut that didn't switch; its own id, so it never replaces the last switch summary.
    static let shortcutId = "shortcut"

    static func noAccount(position: Int, listed: Int) -> AppNotification {
        shortcut("No account \(position)", "Switchboard lists \(listed) account\(listed == 1 ? "" : "s").")
    }

    static func alreadySwitching(to label: String) -> AppNotification {
        shortcut("Already switching", "Wait for the switch to \(label) to finish.")
    }

    static func shortcutFailed(position: Int, error: String) -> AppNotification {
        shortcut("Couldn't switch to account \(position)", error)
    }

    private static func shortcut(_ title: String, _ body: String) -> AppNotification {
        AppNotification(id: shortcutId, title: title, body: body, actions: [], actionTitles: [:], payload: [:])
    }

    static let desktopSwitchId = "desktop-switch"

    /// D6.3: a Desktop switch that worked.
    static func desktopSwitched(to label: String) -> AppNotification {
        AppNotification(id: desktopSwitchId, title: "Claude Desktop switched to \(label)", body: "", actions: [],
                        actionTitles: [:], payload: [:])
    }

    /// D6.3: a Desktop switch that failed.
    static func desktopSwitchFailed(to label: String, error: String) -> AppNotification {
        AppNotification(id: desktopSwitchId, title: "Couldn't switch Claude Desktop to \(label)", body: error,
                        actions: [], actionTitles: [:], payload: [:])
    }

    /// A3.3: *Ask each time*; `folders` are the running sessions' folder names.
    static func ask(to label: String, switchId: UUID, folders: [String], reloadVSCode: Bool) -> AppNotification {
        let count = folders.count
        var body = "Restart \(count) running session\(count == 1 ? "" : "s") on \(label)?"
        let named = folders.filter { !$0.isEmpty }
        if !named.isEmpty { body += " " + named.joined(separator: ", ") }
        if reloadVSCode { body += "\nReload VS Code to use \(label)" }
        return AppNotification(id: askId, title: "Switched to \(label)", body: body, actions: [.restart, .keep],
                               actionTitles: [.restart: "Restart", .keep: "Keep"],
                               payload: ["switchId": switchId.uuidString])
    }

    /// A3.4: a usage threshold crossed.
    static func threshold(_ event: UsageThresholdEvent, label: String, suggestedLabel: String?) -> AppNotification {
        let window = event.window == .fiveHour ? "5-hour limit" : "weekly limit"
        let id = "threshold-\(event.accountId)-\(event.window.rawValue)"
        let title = "\(label) is at \(event.threshold) % of its \(window)"
        guard let suggested = event.suggestedAccountId, let suggestedLabel else {
            return AppNotification(id: id, title: title, body: "No other account has more headroom.", actions: [],
                                   actionTitles: [:], payload: [:])
        }
        return AppNotification(id: id, title: title, body: "\(suggestedLabel) has the most headroom.",
                               actions: [.switchAccount], actionTitles: [.switchAccount: "Switch to \(suggestedLabel)"],
                               payload: ["accountId": suggested])
    }
}
