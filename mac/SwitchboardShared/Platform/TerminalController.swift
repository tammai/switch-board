import Foundation

/// A terminal app Switchboard can script.
public enum TerminalKind: Sendable, Equatable {
    case terminal, iterm
}

/// One tab, found by its tty (`ttys003`).
public struct TerminalTab: Sendable, Equatable {
    /// The app holding the tab.
    public let app: TerminalKind
    /// The tab's tty name, without `/dev/`.
    public let tty: String

    /// A tab in `app` on `tty`.
    public init(app: TerminalKind, tty: String) {
        self.app = app
        self.tty = tty
    }
}

/// What *Focus* brings forward.
public enum FocusTarget: Sendable, Equatable {
    case tab(TerminalTab)
    case vscode(folder: String)
    case orca
}

/// Where a relaunch command goes: the session's own tab, or a new Terminal.app window.
public enum RelaunchTarget: Sendable, Equatable {
    case tab(TerminalTab)
    case newWindow
}

/// How a terminal or app action went.
public enum ControlResult: Sendable, Equatable {
    case done
    /// The tab is gone.
    case notFound
    /// Refused before anything ran (bad tty, folder or command, or a place that can't be focused).
    case refused
    case failed
}

/// Focuses tabs and apps and types commands into tabs; tests use a fake, never a real app.
public protocol TerminalController: Sendable {
    /// Brings `target` to the front.
    func focus(_ target: FocusTarget) async -> ControlResult
    /// Checks, without focusing or typing, that a relaunch into `target` can be done.
    func prepare(_ target: RelaunchTarget) async -> ControlResult
    /// Types `command` and Return into `tab`.
    func type(_ command: String, into tab: TerminalTab) async -> ControlResult
    /// Opens a new Terminal.app window running `command`.
    func openWindow(running command: String) async -> ControlResult
}

/// Terminal.app and iTerm2 through `osascript`, VS Code and Orca through `open` [verify S11].
public struct AppleScriptTerminalController: TerminalController {
    enum Action {
        case focus, type, openWindow, find, checkWindow
    }

    private let runner: any ProcessRunner

    /// A controller running `osascript` and `open` through `runner`.
    public init(runner: any ProcessRunner) {
        self.runner = runner
    }

    public func focus(_ target: FocusTarget) async -> ControlResult {
        switch target {
        case let .tab(tab):
            guard isTTYName(tab.tty) else { return .refused }
            return await osascript(Self.arguments(.focus, tab.app, ["/dev/" + tab.tty]))
        case let .vscode(folder):
            guard folder.hasPrefix("/"), !hasUnsafeCharacter(folder) else { return .refused }
            return await open(["-a", "Visual Studio Code", folder])
        case .orca:
            return await open(["-a", "Orca"])
        }
    }

    public func prepare(_ target: RelaunchTarget) async -> ControlResult {
        switch target {
        case let .tab(tab):
            guard isTTYName(tab.tty) else { return .refused }
            return await osascript(Self.arguments(.find, tab.app, ["/dev/" + tab.tty]))
        case .newWindow:
            // Sends Terminal an Apple event, so a missing Automation permission shows up before anything is stopped.
            return await osascript(Self.arguments(.checkWindow, .terminal, []))
        }
    }

    public func type(_ command: String, into tab: TerminalTab) async -> ControlResult {
        guard isTTYName(tab.tty), !command.isEmpty, !hasUnsafeCharacter(command) else { return .refused }
        return await osascript(Self.arguments(.type, tab.app, ["/dev/" + tab.tty, command]))
    }

    public func openWindow(running command: String) async -> ControlResult {
        guard !command.isEmpty, !hasUnsafeCharacter(command) else { return .refused }
        return await osascript(Self.arguments(.openWindow, .terminal, [command]))
    }

    // The script goes in as `-e` lines and the values after it as `argv`, so no value is ever spliced into code.
    static func arguments(_ action: Action, _ app: TerminalKind, _ argv: [String]) -> [String] {
        script(action, app).split(separator: "\n").flatMap { ["-e", String($0)] } + argv
    }

    private static func script(_ action: Action, _ app: TerminalKind) -> String {
        switch (action, app) {
        case (.openWindow, _):
            terminalCommand("do script (item 1 of argv)\nactivate")
        case (.checkWindow, _):
            // `tell` would launch Terminal; `is running` doesn't. When it isn't running, `do script` launches it later.
            """
            on run argv
            if application "Terminal" is running then
            tell application "Terminal"
            count windows
            end tell
            end if
            return "ok"
            end run
            """
        case (_, .terminal):
            terminalScript(terminalFound[action] ?? "")
        case (_, .iterm):
            itermScript(itermFound[action] ?? "")
        }
    }

    private static let terminalFound: [Action: String] = [
        .focus: "set selected of t to true\nset index of w to 1\nactivate",
        .type: "do script (item 2 of argv) in t"
    ]

    private static let itermFound: [Action: String] = [
        .focus: "select w\nselect t\nselect s\nactivate",
        .type: "tell s to write text (item 2 of argv)"
    ]

    private static func terminalCommand(_ body: String) -> String {
        """
        on run argv
        tell application "Terminal"
        \(body)
        end tell
        return "ok"
        end run
        """
    }

    // Runs `found` on the Terminal.app tab whose tty is `item 1 of argv`.
    private static func terminalScript(_ found: String) -> String {
        """
        on run argv
        tell application "Terminal"
        repeat with w in windows
        repeat with t in tabs of w
        if tty of t is (item 1 of argv) then
        \(found)
        return "ok"
        end if
        end repeat
        end repeat
        end tell
        return "missing"
        end run
        """
    }

    // Runs `found` on the iTerm2 session whose tty is `item 1 of argv`.
    private static func itermScript(_ found: String) -> String {
        """
        on run argv
        tell application "iTerm2"
        repeat with w in windows
        repeat with t in tabs of w
        repeat with s in sessions of t
        if tty of s is (item 1 of argv) then
        \(found)
        return "ok"
        end if
        end repeat
        end repeat
        end repeat
        end tell
        return "missing"
        end run
        """
    }

    private func osascript(_ arguments: [String]) async -> ControlResult {
        guard let result = try? await runner.run(URL(fileURLWithPath: "/usr/bin/osascript"), arguments: arguments,
                                                 environment: nil),
              result.exitCode == 0 else { return .failed }
        switch result.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "ok": return .done
        case "missing": return .notFound
        default: return .failed
        }
    }

    private func open(_ arguments: [String]) async -> ControlResult {
        guard let result = try? await runner.run(URL(fileURLWithPath: "/usr/bin/open"), arguments: arguments,
                                                 environment: nil) else { return .failed }
        return result.exitCode == 0 ? .done : .failed
    }
}

// A pseudo-terminal name: `ttys` and digits.
func isTTYName(_ name: String) -> Bool {
    name.hasPrefix("ttys") && name.count > 4 && name.dropFirst(4).allSatisfy { $0.isASCII && $0.isNumber }
}

// Control characters (C0, C1, DEL) and invisible format or line-separator characters are never typed or offered:
// they could run a line early or make a command read differently from what runs.
func hasUnsafeCharacter(_ text: String) -> Bool {
    text.unicodeScalars.contains { scalar in
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: true
        default: false
        }
    }
}
