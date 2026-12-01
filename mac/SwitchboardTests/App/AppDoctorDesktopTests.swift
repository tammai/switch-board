import Foundation
import Testing
@testable import SwitchboardShared

// Contract DR2.3, DR3.2: the Claude Desktop row and its fix.
@MainActor
@Suite struct AppDoctorDesktopTests {
    @Test func notInstalledIsOkAndInstalledShowsItsVersion() async throws {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)

        await harness.model.runDoctor()
        #expect(try doctorRow(harness, "claude-desktop").state == .passed)
        #expect(try doctorRow(harness, "claude-desktop").detail == "Not installed")

        harness.desktopApp.installedVersion.mutate { $0 = "1.2.3" }
        await harness.model.runDoctor()
        #expect(try doctorRow(harness, "claude-desktop").detail == "Claude Desktop 1.2.3")
    }

    @Test func aDataFolderInAnUnknownShapeIsAWarning() async throws {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)
        harness.desktopApp.installedVersion.mutate { $0 = "1.2.3" }
        let live = harness.home.root.claudeDesktopDataDir
        try FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: live.appendingPathComponent("config.json"))

        await harness.model.runDoctor()

        let row = try doctorRow(harness, "claude-desktop")
        #expect(row.state == .warning)
        #expect(row.detail.hasPrefix("Its files aren't in a shape Switchboard knows"))
    }

    @Test func anInterruptedSwitchIsAProblemTheFixFinishesOnceClaudeIsClosed() async throws {
        let home = try TempHome()
        let first = try AppHarness(home: home)
        await first.model.launch(startLoops: false)
        try await first.addAccount("acc-a", label: "Work")
        try await first.addAccount("acc-b", label: "Personal")
        try DesktopHarness.write(["Cookies": "cookie-work", "config.json": "{}"],
                                 in: home.root.claudeDesktopDataDir)
        let personal = home.root.desktopSnapshotsDir.appendingPathComponent("acc-b")
        try DesktopHarness.write(["Cookies": "cookie-personal", "config.json": "{}"], in: personal)
        try await first.vault.save(DesktopLogin(accountId: "acc-b", snapshotPath: personal.path, status: .ready,
                                                lastVerifiedAt: nil))
        await first.model.saveDesktopLogin(as: "acc-a")
        let captured = LockedBox<TempHome?>(nil)
        await (try first.services).desktop.setOnStep { step in
            guard step == .activeSaved, captured.value == nil else { return }
            let copy = try TempHome()
            try FileManager.default.removeItem(at: copy.url)
            try FileManager.default.copyItem(at: home.url, to: copy.url)
            captured.mutate { $0 = copy }
        }
        await first.model.switchDesktop(to: "acc-b")

        let second = try AppHarness(home: try #require(captured.value))
        second.desktopApp.running.mutate { $0 = true }
        second.desktopApp.installedVersion.mutate { $0 = "1.2.3" }
        await second.model.launch(startLoops: false)
        await second.model.runDoctor()
        let row = try doctorRow(second, "claude-desktop")
        #expect(row.state == .problem)
        #expect(row.fix == .finishDesktopRecovery)

        second.desktopApp.running.mutate { $0 = false }
        await second.model.applyDoctorFix(.finishDesktopRecovery)

        #expect(DesktopHarness.files(in: second.home.root.claudeDesktopDataDir)["Cookies"] == "cookie-work")
        #expect(try doctorRow(second, "claude-desktop").state == .passed)
    }
}
