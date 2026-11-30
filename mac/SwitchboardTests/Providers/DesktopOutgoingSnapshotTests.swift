import Foundation
import Testing
@testable import SwitchboardShared

// Contract D2.4, D3.2–D3.3, D4.2: a switch never loses the outgoing account's saved login.
@Suite struct DesktopOutgoingSnapshotTests {
    typealias Kit = DesktopHarness

    private func previous(_ harness: Kit, _ id: String) -> [String: String] {
        Kit.files(in: harness.home.root.desktopPreviousDir.appendingPathComponent(id))
    }

    @Test func switchingKeepsTheOutgoingAccountsPreviousSnapshotBesideIt() async throws {
        let harness = try Kit()
        try await harness.standardSetup()

        try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)

        #expect(Kit.files(in: harness.snapshotDir(Kit.idA)) == Kit.loginA)
        #expect(previous(harness, Kit.idA) == ["Cookies": "stale-a"])
        let backups = try FileManager.default.contentsOfDirectory(atPath: harness.home.root.desktopBackupsDir.path)
            .filter { !$0.hasPrefix(".") }
        #expect(backups.count == 1)
    }

    @Test func switchingWhileDesktopIsSignedOutKeepsTheOutgoingSnapshot() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        for name in Set(Kit.loginA.keys.compactMap { $0.split(separator: "/").first.map(String.init) }) {
            try FileManager.default.removeItem(at: harness.dataDir.appendingPathComponent(name))
        }

        try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)

        #expect(Kit.files(in: harness.snapshotDir(Kit.idA)) == ["Cookies": "stale-a"])
        #expect(harness.liveLogin == Kit.loginB)
        #expect(try await harness.desktopActive() == Kit.idB)
    }

    @Test func thePreviousCopyOutlivesBackupRotation() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        try await harness.addSnapshot("acc-c", files: ["Cookies": "cookie-c", "config.json": #"{"account":"c"}"#])

        try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        for round in 0..<12 {
            harness.clock.advance(by: 1)
            let target = round.isMultiple(of: 2) ? "acc-c" : Kit.idB
            try await harness.provider.switchTo(accountId: target, confirmed: false, origin: .switchboard)
        }

        #expect(previous(harness, Kit.idA) == ["Cookies": "stale-a"])
    }

    @Test func aFailedSwitchPutsTheOutgoingSnapshotBack() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        await harness.provider.setOnStep { step in
            if case .itemCopied = step { throw DesktopError.ioFailure("test: copy failed") }
        }

        await #expect(throws: (any Error).self) {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        }

        #expect(Kit.files(in: harness.snapshotDir(Kit.idA)) == ["Cookies": "stale-a"])
        #expect(harness.liveLogin == Kit.loginA)
        #expect(try await harness.desktopActive() == Kit.idA)
    }

    @Test func aKillBetweenMovingTheSnapshotAsideAndSavingTheNewOneIsUndoneAtLaunch() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let captured = LockedBox<TempHome?>(nil)
        let home = harness.home
        await harness.provider.setOnStep { step in
            guard step == .outgoingMovedAside, captured.value == nil else { return }
            let copy = try TempHome()
            try FileManager.default.removeItem(at: copy.url)
            try FileManager.default.copyItem(at: home.url, to: copy.url)
            captured.mutate { $0 = copy }
        }
        try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        let crashed = try Kit(home: try #require(captured.value))

        #expect(await crashed.provider.recoverInterruptedOperation() == .restored)

        #expect(Kit.files(in: crashed.snapshotDir(Kit.idA)) == ["Cookies": "stale-a"])
        #expect(crashed.liveLogin == Kit.loginA)
    }

    /// A's snapshot `stale-a` with an older previous copy `older-a` beside it.
    private func withOlderPrevious(_ harness: Kit) async throws {
        try await harness.standardSetup()
        try Kit.write(["Cookies": "older-a"], in: harness.home.root.desktopPreviousDir.appendingPathComponent(Kit.idA))
    }

    /// Runs a switch to B and returns a copy of the home as it was when `kill` was reported.
    private func killed(_ harness: Kit, at kill: @escaping @Sendable (DesktopSwapStep) -> Bool) async throws -> Kit {
        let captured = LockedBox<TempHome?>(nil)
        let home = harness.home
        await harness.provider.setOnStep { step in
            guard kill(step), captured.value == nil else { return }
            let copy = try TempHome()
            try FileManager.default.removeItem(at: copy.url)
            try FileManager.default.copyItem(at: home.url, to: copy.url)
            captured.mutate { $0 = copy }
        }
        try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        return try Kit(home: try #require(captured.value))
    }

    @Test func aKillAfterTheOutgoingSaveIsUndoneWithThePreviousCopy() async throws {
        let harness = try Kit()
        try await withOlderPrevious(harness)
        let crashed = try await killed(harness) { $0 == .outgoingSaved }

        #expect(await crashed.provider.recoverInterruptedOperation() == .restored)

        #expect(Kit.files(in: crashed.snapshotDir(Kit.idA)) == ["Cookies": "stale-a"])
        #expect(previous(crashed, Kit.idA) == ["Cookies": "older-a"])
        #expect(crashed.liveLogin == Kit.loginA)
        #expect(try await crashed.desktopActive() == Kit.idA)
    }

    @Test func aSwitchFailingInsideTheOutgoingSaveKeepsTheOlderPreviousCopy() async throws {
        let harness = try Kit()
        try await withOlderPrevious(harness)
        await harness.provider.setOnStep { step in
            if step == .outgoingMovedAside { throw DesktopError.ioFailure("test: save failed") }
        }

        await #expect(throws: (any Error).self) {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        }

        #expect(Kit.files(in: harness.snapshotDir(Kit.idA)) == ["Cookies": "stale-a"])
        #expect(previous(harness, Kit.idA) == ["Cookies": "older-a"])
        #expect(harness.liveLogin == Kit.loginA)
    }

    @Test func aKillWhileTheTargetIsCopiedInLeavesTheOutgoingSnapshotUntouched() async throws {
        let harness = try Kit()
        try await withOlderPrevious(harness)
        let crashed = try await killed(harness) { if case .itemCopied = $0 { true } else { false } }

        #expect(Kit.files(in: crashed.snapshotDir(Kit.idA)) == ["Cookies": "stale-a"])
        #expect(await crashed.provider.recoverInterruptedOperation() == .restored)
        #expect(Kit.files(in: crashed.snapshotDir(Kit.idA)) == ["Cookies": "stale-a"])
        #expect(previous(crashed, Kit.idA) == ["Cookies": "older-a"])
    }

    @Test func signingInAnotherKeepsThePreviousCopyToo() async throws {
        let harness = try Kit()
        try await harness.standardSetup()

        try await harness.provider.signInAnother(confirmed: false)

        #expect(Kit.files(in: harness.snapshotDir(Kit.idA)) == Kit.loginA)
        #expect(previous(harness, Kit.idA) == ["Cookies": "stale-a"])
    }

    @Test func aFailingSnapshotStepNeverDeletesTheSwitchBackup() async throws {
        let harness = try Kit()
        try await harness.standardSetup()
        let locked = harness.dataDir.appendingPathComponent("Cookies-journal")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path) }

        await #expect(throws: (any Error).self) {
            try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        }

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: locked.path)
        #expect(harness.liveLogin == Kit.loginA)
        #expect(Kit.files(in: harness.snapshotDir(Kit.idA)) == ["Cookies": "stale-a"])
        let backups = harness.home.root.desktopBackupsDir
        let names = try FileManager.default.contentsOfDirectory(atPath: backups.path).filter { !$0.hasPrefix(".") }
        #expect(names.count == 1)
        let manifest = backups.appendingPathComponent(try #require(names.first)).appendingPathComponent("manifest.json")
        #expect(FileManager.default.fileExists(atPath: manifest.path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: harness.home.root.desktopSnapshotsDir.path)
        #expect(!leftovers.contains { $0.hasPrefix(".acc-a.sbtmp-") })
    }
}
