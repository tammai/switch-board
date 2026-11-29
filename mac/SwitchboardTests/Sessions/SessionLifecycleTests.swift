import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct SessionLifecycleTests {
    private let clock = FakeClock()

    private func registry(_ home: TempHome, _ scanner: FakeScanner) -> SessionRegistry {
        SessionRegistry(root: home.root, scanner: scanner, clock: clock, profiles: { [] })
    }

    @Test func aSessionWhoseProcessIsGoneShowsEndedForOneMinuteThenItsFileIsRemoved() async throws {
        let home = try TempHome()
        let file = try writeSessionFile(home, hookFields(id: "s1", pid: 501, state: "working"))
        let scanner = FakeScanner(processTree(terminalApp, claudePid: 501))
        let registry = registry(home, scanner)
        #expect(await registry.refresh().first?.state == .working)

        scanner.processes.mutate { $0.removeAll { $0.pid == 501 } }
        #expect(await registry.refresh().first?.state == .endedUnexpectedly)
        clock.advance(by: 59)
        #expect(await registry.refresh().first?.state == .endedUnexpectedly)
        #expect(FileManager.default.fileExists(atPath: file.path))

        clock.advance(by: 2)
        #expect(await registry.refresh().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func aPidNowHeldByAnotherProgramCountsAsGone() async throws {
        let home = try TempHome()
        try writeSessionFile(home, hookFields(id: "s1", pid: 501))
        var scan = processTree(terminalApp, claudePid: 501)
        scan[3] = ScannedProcess(pid: 501, ppid: 1501, tty: "ttys003", executable: "/usr/bin/vim")
        let sessions = await registry(home, FakeScanner(scan)).refresh()

        #expect(sessions.map(\.state) == [.endedUnexpectedly])
    }

    @Test func aClaudeOnAnotherTtyThanTheFileNamesCountsAsGone() async throws {
        let home = try TempHome()
        try writeSessionFile(home, hookFields(id: "s1", pid: 501, tty: "ttys003"))
        let scan = processTree(terminalApp, claudePid: 501, tty: "ttys009")
        let sessions = await registry(home, FakeScanner(scan)).refresh()

        #expect(sessions.first { $0.id == "s1" }?.state == .endedUnexpectedly)
    }

    @Test func aRemovedFileDropsItsRowAtTheNextRefresh() async throws {
        let home = try TempHome()
        let file = try writeSessionFile(home, hookFields(id: "s1", pid: 501))
        let scanner = FakeScanner(processTree(terminalApp, claudePid: 501))
        let registry = registry(home, scanner)
        #expect(await registry.refresh().map(\.id) == ["s1"])

        try FileManager.default.removeItem(at: file)
        scanner.processes.mutate { $0.removeAll { $0.pid == 501 } }
        #expect(await registry.refresh().isEmpty)
    }

    @Test func updatesRefreshEverySecondSoANewSessionShowsWithinTwoSeconds() async throws {
        let home = try TempHome()
        let scanner = FakeScanner(processTree(terminalApp, claudePid: 501))
        let registry = registry(home, scanner)
        let started = clock.now()
        var updates = registry.updates(every: 1).makeAsyncIterator()

        let first = try #require(await updates.next())
        #expect(first.allSatisfy { $0.fromProcessScanOnly })
        try writeSessionFile(home, hookFields(id: "s1", pid: 501))
        let second = try #require(await updates.next())

        #expect(second.map(\.id) == ["s1"])
        #expect(clock.now().timeIntervalSince(started) == 1)
    }

    @Test func aFailedScanKeepsFileStatesAndMarksNothingEnded() async throws {
        let home = try TempHome()
        try writeSessionFile(home, hookFields(id: "s1", pid: 501, state: "working"))
        let scanner = FakeScanner(processTree(terminalApp, claudePid: 501) + processTree(itermApp, claudePid: 777))
        scanner.failing.mutate { $0 = true }
        let registry = registry(home, scanner)

        let sessions = await registry.refresh()
        clock.advance(by: 120)
        let later = await registry.refresh()

        #expect(sessions.map(\.id) == ["s1"])
        #expect(sessions.first?.state == .working)
        #expect(sessions.first?.place == .unknown)
        #expect(later.map(\.state) == [.working])
    }
}
