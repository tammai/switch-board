import Foundation

/// The Claude Desktop app as Switchboard may drive it: there is deliberately no force quit (contract D3.1).
public protocol DesktopAppControlling: Sendable {
    /// Whether Claude is running.
    func isRunning() async -> Bool
    /// Asks Claude to quit the way ⌘Q does; false when there was nothing to ask.
    func requestQuit() async -> Bool
    /// Opens Claude; false when it couldn't be opened.
    func open() async -> Bool
    /// The installed app's version; nil when Claude Desktop isn't installed (contract DR2.3).
    func version() async -> String?
}
