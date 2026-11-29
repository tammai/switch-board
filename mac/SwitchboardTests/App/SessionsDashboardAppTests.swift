import Foundation
import Testing
@testable import SwitchboardShared

// Contract D2.3, D6.1 and A4.3: the app feeds the dashboard and the badge; looking at it has no side effect.
@MainActor
@Suite struct SessionsDashboardAppTests {
    private func launchWithOneSession(state: String) async throws -> AppHarness {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)
        let dir = try await harness.addAccount("acc-w", label: "Work")
        await harness.model.reload()
        let event = state == "needs_you" ? "Notification" : "Stop"
        try writeSessionFile(harness.home, hookFields(state: state, event: event, configDir: dir.path))
        harness.scanner.processes.mutate { $0 = processTree(terminalApp, claudePid: 501) }
        await harness.model.reloadSessions()
        return harness
    }

    @Test func theDashboardListsTheRegistrysSessionsAndTheBadgeMatchesItsCount() async throws {
        let harness = try await launchWithOneSession(state: "needs_you")
        defer { harness.model.shutdown() }
        let dashboard = harness.model.sessionsDashboard

        #expect(dashboard.items.map(\.accountLabel) == ["Work"])
        #expect(dashboard.items.map(\.project) == ["app"])
        #expect(dashboard.needsYouCount == 1)
        #expect(harness.model.menuBarIcon.needsYouCount == 1)
    }

    @Test func showingGroupingFilteringSearchingAndSelectingHaveNoSideEffect() async throws {
        let harness = try await launchWithOneSession(state: "working")
        defer { harness.model.shutdown() }
        let before = try harness.snapshotOutsideOwnFolders()
        let dashboard = harness.model.sessionsDashboard

        for grouping in SessionGrouping.allCases { dashboard.grouping = grouping }
        dashboard.needsYouOnly = true
        dashboard.needsYouOnly = false
        dashboard.searchText = "app"
        dashboard.selection = Set(dashboard.items.map(\.id))
        _ = dashboard.groups
        _ = dashboard.selectionMoveTargets
        await harness.model.reloadSessions()

        #expect(harness.signaller.sent.isEmpty)
        #expect(harness.terminals.calls.isEmpty)
        #expect(harness.workspace.isUntouched)
        #expect(try harness.snapshotOutsideOwnFolders() == before)
        #expect(harness.model.integrations.allSatisfy { !$0.isOn })
    }
}
