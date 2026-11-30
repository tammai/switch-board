import AppKit
import SwiftUI
import SwitchboardShared

@main
struct SwitchboardApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            PopoverView(model: delegate.model)
        } label: {
            MenuBarLabel(state: delegate.model.menuBarIcon)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Builds the model once and launches it; notification answers come back through it.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let notifier = UserNotifier()
    private(set) lazy var model = AppModel.live(notifier: notifier, loginItem: LoginItem(),
                                                desktopApp: ClaudeDesktopApp())

    func applicationDidFinishLaunching(_ notification: Notification) {
        notifier.activate { [weak self] action, payload in
            Task { @MainActor in await self?.model.handleNotificationAction(action, payload: payload) }
        }
        GlobalShortcuts.register(model: model)
        Task { await model.launch() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.shutdown()
    }
}
