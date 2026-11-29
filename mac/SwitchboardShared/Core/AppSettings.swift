import Foundation

/// What to do with running sessions on a switch.
public enum OnSwitch: String, Codable, Sendable {
    case restart, keep, ask
}

/// What the widget may show.
public enum WidgetPrivacy: String, Codable, Sendable {
    case labelsOnly = "labels_only"
    case full
}

/// User settings with the defaults of docs/schema.md; stored one key per row (contract C1.5).
public struct AppSettings: Codable, Sendable, Equatable {
    /// Use Orca when it is available.
    public var useOrca = true
    /// Show session titles in the dashboard.
    public var showSessionTitles = true
    /// Keep the Sessions panel above other windows.
    public var sessionsPanelOnTop = false
    /// What happens to running sessions on a switch.
    public var onSwitch = OnSwitch.keep
    /// How long a restart waits for a session to go idle.
    public var restartMaxWaitSec = 120
    /// Share `projects/` across profiles.
    public var shareHistory = true
    /// Usage percentages that notify.
    public var notifyThresholds = [80, 95]
    /// Notify when Orca switches the account.
    public var notifyOnOrcaSwitch = true
    /// Orca polling interval when its subscription is unavailable.
    public var orcaPollSec = 30
    /// Endpoint polling interval while sessions run.
    public var endpointPollActiveMin = 5
    /// Endpoint polling interval while idle.
    public var endpointPollInactiveMin = 30
    /// What the widget may show.
    public var widgetPrivacy = WidgetPrivacy.labelsOnly
    /// Start at login.
    public var launchAtLogin = false
    /// Poll the usage endpoint, which reads Claude Code's token from the Keychain (contract U4.4).
    public var usageEndpoint = false

    /// The defaults.
    public init() {}

    public init(from decoder: any Decoder) throws {
        // Each key decodes on its own so one bad or missing value falls back to its default only.
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? container.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        useOrca = value(.useOrca, defaults.useOrca)
        showSessionTitles = value(.showSessionTitles, defaults.showSessionTitles)
        sessionsPanelOnTop = value(.sessionsPanelOnTop, defaults.sessionsPanelOnTop)
        onSwitch = value(.onSwitch, defaults.onSwitch)
        restartMaxWaitSec = value(.restartMaxWaitSec, defaults.restartMaxWaitSec)
        shareHistory = value(.shareHistory, defaults.shareHistory)
        notifyThresholds = value(.notifyThresholds, defaults.notifyThresholds)
        notifyOnOrcaSwitch = value(.notifyOnOrcaSwitch, defaults.notifyOnOrcaSwitch)
        orcaPollSec = value(.orcaPollSec, defaults.orcaPollSec)
        endpointPollActiveMin = value(.endpointPollActiveMin, defaults.endpointPollActiveMin)
        endpointPollInactiveMin = value(.endpointPollInactiveMin, defaults.endpointPollInactiveMin)
        widgetPrivacy = value(.widgetPrivacy, defaults.widgetPrivacy)
        launchAtLogin = value(.launchAtLogin, defaults.launchAtLogin)
        usageEndpoint = value(.usageEndpoint, defaults.usageEndpoint)
    }
}
