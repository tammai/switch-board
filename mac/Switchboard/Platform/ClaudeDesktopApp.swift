import AppKit
import SwitchboardShared

/// Claude Desktop through `NSRunningApplication` and `NSWorkspace` [verify S4: bundle id].
struct ClaudeDesktopApp: DesktopAppControlling {
    static let bundleIdentifier = "com.anthropic.claudefordesktop"

    func isRunning() async -> Bool {
        await MainActor.run { !Self.running().isEmpty }
    }

    func requestQuit() async -> Bool {
        // terminate() is the app's own quit (as ⌘Q); forceTerminate() is never called (contract D3.1).
        await MainActor.run {
            let apps = Self.running()
            return !apps.isEmpty && apps.map { $0.terminate() }.contains(true)
        }
    }

    func open() async -> Bool {
        guard let url = await MainActor.run(body: {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIdentifier)
        }) else { return false }
        do {
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
            return true
        } catch {
            return false
        }
    }

    func version() async -> String? {
        await MainActor.run {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIdentifier)
                // Read fresh each time: `Bundle` caches what it first read, so an update wouldn't show.
                .flatMap { NSDictionary(contentsOf: $0.appendingPathComponent("Contents/Info.plist")) }
                .flatMap { $0["CFBundleShortVersionString"] as? String }
        }
    }

    @MainActor private static func running() -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
    }
}
