import Foundation
import Testing
@testable import SwitchboardShared

// Review round 1 of the doctor: Desktop work in progress, runs in order, `claude --version` edge cases, the pointer.
@MainActor
@Suite struct AppDoctorReviewR1Tests {
    private func launched() async throws -> AppHarness {
        let harness = try AppHarness()
        await harness.model.launch(startLoops: false)
        try await harness.addAccount("acc-a", label: "Work")
        await harness.model.reload()
        return harness
    }

    private func leaveJournal(_ harness: AppHarness) throws {
        let journal = harness.home.root.desktopJournalFile
        try FileManager.default.createDirectory(at: journal.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(#"{"backupId":"x","activeAccountId":null,"targetAccountId":null}"#.utf8).write(to: journal)
    }

    // UI-001, SEC-001, CR-005
    @Test func duringADesktopChangeTheRowOffersNoFixAndAFixDoesNothing() async throws {
        let harness = try await launched()
        try leaveJournal(harness)
        harness.model.isDesktopBusy = true

        await harness.model.runDoctor()
        let row = try doctorRow(harness, "claude-desktop")
        #expect(row.fix == nil)
        #expect(row.detail == "A Claude Desktop change is running")

        await harness.model.applyDoctorFix(.finishDesktopRecovery)
        #expect(FileManager.default.fileExists(atPath: harness.home.root.desktopJournalFile.path))
    }

    // SEC-001: the provider itself refuses a recovery while one of its operations runs.
    @Test func recoveryIsRefusedWhileADesktopOperationRuns() async throws {
        let kit = try DesktopHarness()
        try await kit.standardSetup()
        kit.app.running.mutate { $0 = true }
        let gate = Gate()
        kit.app.quitGate.mutate { $0 = gate }
        let provider = kit.provider
        let switching = Task {
            try await provider.switchTo(accountId: DesktopHarness.idB, confirmed: true, origin: .switchboard)
        }
        while await gate.waiting == 0 { await Task.yield() }

        #expect(await provider.recoverInterruptedOperation() == .busy)

        await gate.open()
        try await switching.value
    }

    // CR-002
    @Test func aFixDuringARunWaitsAndTheRowsAreFresh() async throws {
        let harness = try await launched()
        await harness.model.switchCode(to: "acc-a")
        await harness.model.outcomesHandled(atLeast: 1)
        try Data("/elsewhere".utf8).write(to: harness.home.root.pointerFile)

        async let first: Void = harness.model.runDoctor()
        await harness.model.applyDoctorFix(.repairPointer)
        await first

        #expect(try doctorRow(harness, "pointer").state == .passed)
        #expect(!harness.model.isDoctorRunning)
    }

    // CR-004: the doctor and the repair compare the pointer the same way.
    @Test func aPointerSpelledDifferentlyIsAProblemTheFixRewrites() async throws {
        let harness = try await launched()
        await harness.model.switchCode(to: "acc-a")
        await harness.model.outcomesHandled(atLeast: 1)
        let work = harness.home.root.profilesDir.appendingPathComponent("acc-a/home")
        try Data((work.path + "/.").utf8).write(to: harness.home.root.pointerFile)

        await harness.model.runDoctor()
        #expect(try doctorRow(harness, "pointer").state == .problem)
        #expect(try doctorRow(harness, "pointer").detail == "Doesn't follow Work")

        await harness.model.applyDoctorFix(.repairPointer)
        #expect(try doctorRow(harness, "pointer").state == .passed)
    }

    // CR-007
    @Test func aFailingClaudeIsAWarning() async throws {
        let harness = try await launched()
        try installClaude(harness, script: "echo broken; exit 3")

        await harness.model.runDoctor()

        #expect(try doctorRow(harness, "claude-code").state == .warning)
        #expect(try doctorRow(harness, "claude-code").detail == "Couldn't read its version")
    }

    // CR-006, SEC-002: a `claude` that ignores SIGTERM doesn't hold the doctor past its timeout.
    @Test func aHangingClaudeDoesNotHoldTheDoctor() async throws {
        let harness = try await launched()
        try installClaude(harness, script: "trap '' TERM; sleep 6")
        let started = Date()

        await harness.model.runDoctor()

        #expect(Date().timeIntervalSince(started) < 4)
        #expect(try doctorRow(harness, "claude-code").detail == "Couldn't read its version")
        #expect(!harness.model.isDoctorRunning)
    }

    // CR-001, SEC-003
    @Test func aTokenAcrossTheCutAndControlCharactersNeverReachTheRow() async throws {
        let harness = try await launched()
        // A bare token (no known prefix) starting at column 62: cut first, its 18 shown characters would be too short
        // to look like a token; redacted first, none of it shows.
        let token = "Q7v" + String(repeating: "Zk9P", count: 15)
        let filler = String(repeating: "x", count: 54)
        try installClaude(harness, script: "printf '\\033[31m2.1.80 \(filler) \(token)\\033[0m\\n'")

        await harness.model.runDoctor()

        let detail = try doctorRow(harness, "claude-code").detail
        #expect(!detail.contains("Q7vZk9P"))
        #expect(!detail.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) })
        #expect(detail.hasPrefix("2.1.80"))
        #expect(detail.count <= 80)
    }

    // CR-014
    @Test func aClaudeThatCannotStartIsCouldntCheck() async throws {
        let harness = try await launched()
        let url = harness.home.root.home.appendingPathComponent(".local/bin/claude")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/nonexistent/interpreter\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)

        await harness.model.runDoctor()

        #expect(try doctorRow(harness, "claude-code").detail.hasPrefix("Couldn't check: "))
    }

    // SEC-004
    @Test func aClaudeStillHangingFromAnEarlierRunIsNotStartedAgain() async throws {
        let harness = try await launched()
        // The log sits beside the script: the fake inherits the test runner's environment, so $HOME
        // isn't the temp home.
        let script = "echo started >> \"$(dirname \"$0\")/claude-runs\"; trap '' TERM; sleep 6"
        try installClaude(harness, script: script)

        await harness.model.runDoctor()
        await harness.model.runDoctor()

        let log = harness.home.root.home.appendingPathComponent(".local/bin/claude-runs")
        let runs = try String(contentsOf: log, encoding: .utf8)
        #expect(runs.split(separator: "\n").count == 1)
        #expect(try doctorRow(harness, "claude-code").detail.contains("hasn't exited"))
    }
}
