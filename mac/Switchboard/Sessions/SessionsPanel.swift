import AppKit
import SwiftUI
import SwitchboardShared

/// The pop-out Sessions panel: an `NSPanel`, the only window besides the popover (CLAUDE.md, DESIGN.md §10).
@MainActor
final class SessionsPanelController {
    static let shared = SessionsPanelController()

    private static let defaultSize = NSSize(width: 960, height: 600)
    private static let frameName = "SwitchboardSessionsPanel"
    private var panel: NSPanel?

    func show(model: AppModel) {
        let panel = panel ?? makePanel(model: model)
        self.panel = panel
        apply(onTop: model.settings.sessionsPanelOnTop)
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    private func apply(onTop: Bool) {
        panel?.level = onTop ? .floating : .normal
    }

    private func makePanel(model: AppModel) -> NSPanel {
        let style: NSWindow.StyleMask = [.titled, .closable, .resizable, .utilityWindow, .fullSizeContentView]
        let panel = SessionsPanel(contentRect: NSRect(origin: .zero, size: Self.defaultSize), styleMask: style,
                                  backing: .buffered, defer: false)
        panel.title = "Sessions"
        panel.minSize = NSSize(width: 720, height: 420)
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.toolbarStyle = .unified
        let host = NSHostingController(rootView: SessionsPanelView(model: model) { [weak self] onTop in
            self?.apply(onTop: onTop)
        })
        // The SwiftUI toolbar and search field land in the panel's own toolbar (system glass, DESIGN.md §5).
        host.sceneBridgingOptions = [.toolbars]
        host.sizingOptions = []
        panel.contentViewController = host
        panel.setContentSize(Self.defaultSize)
        if !panel.setFrameUsingName(Self.frameName) { panel.center() }
        panel.setFrameAutosaveName(Self.frameName)
        return panel
    }
}

/// Esc closes the panel back into the menu bar (DESIGN.md §12).
private final class SessionsPanel: NSPanel {
    override func cancelOperation(_ sender: Any?) {
        close()
    }
}
