/// A global shortcut the app registers (contract A7.1).
public struct GlobalShortcut: Sendable, Equatable, Identifiable {
    public enum Action: Sendable, Equatable {
        case openPopover, openSessionsPanel
        case switchCode(position: Int)
    }

    /// The storage name; the shortcut library forbids dots in it.
    public let name: String
    public let title: String
    /// The key pressed with Control-Option-Command until the user records another.
    public let initialKey: String
    public let action: Action

    public var id: String { name }

    public static let all: [GlobalShortcut] = [
        GlobalShortcut(name: "openPopover", title: "Open Switchboard", initialKey: "c", action: .openPopover),
        GlobalShortcut(name: "openSessionsPanel", title: "Open Sessions panel", initialKey: "s",
                       action: .openSessionsPanel)
    ] + (1...9).map { position in
        GlobalShortcut(name: "switchCode\(position)", title: "Switch Code to account \(position)",
                       initialKey: String(position), action: .switchCode(position: position))
    }
}
