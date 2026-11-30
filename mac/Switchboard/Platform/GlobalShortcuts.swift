import AppKit
import KeyboardShortcuts
import SwitchboardShared

/// Registers the global shortcuts of contract A7 with `KeyboardShortcuts`, which stores them in user defaults.
@MainActor
enum GlobalShortcuts {
    private static let keys: [String: KeyboardShortcuts.Key] = [
        "c": .c, "s": .s, "1": .one, "2": .two, "3": .three, "4": .four, "5": .five, "6": .six, "7": .seven,
        "8": .eight, "9": .nine
    ]

    /// One name per shortcut, made once: making a name stores its initial key unless the user already chose one.
    private static let names: [String: KeyboardShortcuts.Name] = Dictionary(
        uniqueKeysWithValues: GlobalShortcut.all.map { shortcut in
            let initial = keys[shortcut.initialKey].map {
                KeyboardShortcuts.Shortcut($0, modifiers: [.control, .option, .command])
            }
            return (shortcut.name, KeyboardShortcuts.Name(shortcut.name, initial: initial))
        })

    static func name(_ shortcut: GlobalShortcut) -> KeyboardShortcuts.Name {
        names[shortcut.name] ?? KeyboardShortcuts.Name(shortcut.name)
    }

    static func register(model: AppModel) {
        for shortcut in GlobalShortcut.all {
            KeyboardShortcuts.onKeyUp(for: name(shortcut)) {
                perform(shortcut.action, model: model)
            }
        }
    }

    private static func perform(_ action: GlobalShortcut.Action, model: AppModel) {
        switch action {
        case .openPopover:
            togglePopover()
        case .openSessionsPanel:
            SessionsPanelController.shared.show(model: model)
        case .switchCode(let position):
            Task { await model.switchCode(toListPosition: position) }
        }
    }

    /// SwiftUI can't open a `MenuBarExtra` from code, so this clicks its status item in the status bar window; if
    /// macOS ever renames that window or hides the button, the key does nothing.
    private static func togglePopover() {
        for window in NSApp.windows where window.className == "NSStatusBarWindow" {
            if let button = window.contentView.flatMap(statusButton(in:)) {
                // Without activation the popover can open without key focus, and ⌘1–5, Esc and ⌘Q miss it.
                NSApp.activate()
                button.performClick(nil)
                return
            }
        }
    }

    private static func statusButton(in view: NSView) -> NSStatusBarButton? {
        if let button = view as? NSStatusBarButton { return button }
        for subview in view.subviews {
            if let button = statusButton(in: subview) { return button }
        }
        return nil
    }
}
