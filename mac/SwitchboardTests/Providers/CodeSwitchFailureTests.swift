import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct CodeSwitchFailureTests {
    /// Makes the pointer unwritable: its folder is a file.
    func breakPointer(_ harness: ProviderHarness) throws {
        let folder = harness.home.root.switchboardDir
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        try Data("not a folder".utf8).write(to: folder)
    }

    @Test func aPointerThatCantBeWrittenFailsANativeSwitchAndStoresNothing() async throws {
        let harness = try ProviderHarness()
        try await harness.addSwitchboardAccount("acct-a")
        try await harness.addSwitchboardAccount("acct-b")
        try await harness.provider.switchTo(accountId: "acct-a", origin: .switchboard)
        let before = try await harness.vault.activeState(.code)
        try breakPointer(harness)

        await #expect(throws: CodeSwitchError.pointerFailed) {
            try await harness.provider.switchTo(accountId: "acct-b", origin: .switchboard)
        }
        #expect(try await harness.vault.activeState(.code) == before)
        let last = try #require(try await harness.codeEvents().last)
        #expect(last.result == .failed)
        #expect(last.toAccountId == "acct-b")
        #expect(last.via == .native)
    }

    @Test func aPointerThatCantBeWrittenAfterOrcaAcceptedKeepsOrcasStateAndIsRepairedLater() async throws {
        let harness = try ProviderHarness(orcaRunning: true)
        try await harness.addSwitchboardAccount("acct-a")
        try await harness.provider.switchTo(accountId: "acct-a", origin: .switchboard)
        try await harness.listOrcaAccounts()
        let id = try await harness.accountId(orcaId: ProviderHarness.idA)
        try breakPointer(harness)

        await #expect(throws: CodeSwitchError.pointerFailed) {
            try await harness.provider.switchTo(accountId: id, origin: .switchboard)
        }
        #expect(harness.orcaSelects == [ProviderHarness.idA])
        #expect(try await harness.vault.activeState(.code)?.accountId == id)
        let last = try #require(try await harness.codeEvents().last)
        #expect(last.result == .failed)
        #expect(last.via == .orca)

        try FileManager.default.removeItem(at: harness.home.root.switchboardDir)
        await harness.provider.repairPointer()
        #expect(harness.pointerPath == harness.orcaHome(ProviderHarness.idA).path)
    }

    @Test func anActiveStateThatCantBeStoredPutsThePointerBack() async throws {
        let harness = try ProviderHarness()
        let dirA = try await harness.addSwitchboardAccount("acct-a")
        try await harness.addSwitchboardAccount("acct-b")
        try await harness.provider.switchTo(accountId: "acct-a", origin: .switchboard)
        await harness.provider.failActiveStateSavesForTesting(true)

        await #expect(throws: CodeSwitchError.storeFailed) {
            try await harness.provider.switchTo(accountId: "acct-b", origin: .switchboard)
        }
        #expect(harness.pointerPath == dirA.path)
        #expect(try await harness.vault.activeState(.code)?.accountId == "acct-a")
        #expect(try await harness.codeEvents().last?.result == .failed)
    }

    @Test func anActiveStateThatCantBeStoredBeforeAnOrcaSelectRunsNoSelect() async throws {
        let harness = try ProviderHarness(orcaRunning: true)
        try await harness.listOrcaAccounts()
        let id = try await harness.accountId(orcaId: ProviderHarness.idA)
        await harness.provider.failActiveStateSavesForTesting(true)

        await #expect(throws: CodeSwitchError.storeFailed) {
            try await harness.provider.switchTo(accountId: id, origin: .switchboard)
        }
        #expect(harness.orcaSelects.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: harness.home.root.pointerFile.path))
    }
}

@Suite(.timeLimit(.minutes(1))) struct CodeSwitchOrderTests {
    @Test func aSwitchStartedDuringAnotherWaitsForIt() async throws {
        let harness = try ProviderHarness(orcaRunning: true)
        let dirB = try await harness.addSwitchboardAccount("acct-b")
        try await harness.listOrcaAccounts()
        let id = try await harness.accountId(orcaId: ProviderHarness.idA)
        let second = LockedBox<Task<SwitchEvent, any Error>?>(nil)
        let secondRanDuringFirst = LockedBox(true)
        defer { harness.runner.afterSelect.mutate { $0 = nil } }
        harness.runner.afterSelect.mutate { hook in
            hook = {
                guard second.value == nil else { return }
                let task = Task { try await harness.provider.switchTo(accountId: "acct-b", origin: .widget) }
                second.mutate { $0 = task }
                // Long enough for an unqueued native switch to finish.
                try? await Task.sleep(for: .milliseconds(300))
                secondRanDuringFirst.mutate { $0 = harness.pointerPath == dirB.path }
            }
        }

        try await harness.provider.switchTo(accountId: id, origin: .switchboard)
        let task = try #require(second.value)
        let event = try await task.value

        #expect(!secondRanDuringFirst.value)
        #expect(event.fromAccountId == id)
        #expect(harness.pointerPath == dirB.path)
        #expect(try await harness.codeEvents().map(\.toAccountId) == [id, "acct-b"])
    }

    @Test func observersAreToldOncePerSwitchAndMayStartAnother() async throws {
        let harness = try ProviderHarness()
        let dirA = try await harness.addSwitchboardAccount("acct-a")
        let stream = await harness.provider.outcomes()
        let observer = Task {
            var seen: [CodeSwitchOutcome] = []
            for await outcome in stream {
                seen.append(outcome)
                if outcome.accountId == "acct-a" {
                    _ = try? await harness.provider.switchTo(accountId: Account.systemId, origin: .shortcut)
                }
                if seen.count == 2 { break }
            }
            return seen
        }

        try await harness.provider.switchTo(accountId: "acct-a", origin: .widget)

        #expect(await observer.value == [
            CodeSwitchOutcome(accountId: "acct-a", configDir: URL(fileURLWithPath: dirA.path), changedBy: .widget,
                              succeeded: true),
            CodeSwitchOutcome(accountId: Account.systemId, configDir: nil, changedBy: .shortcut, succeeded: true)
        ])
        #expect(harness.pointerPath == "")
    }

    @Test func aFailedSwitchIsReportedAndARefusedOneIsNot() async throws {
        let harness = try ProviderHarness()
        let dirA = try await harness.addSwitchboardAccount("acct-a")
        let stream = await harness.provider.outcomes()
        _ = try? await harness.provider.switchTo(accountId: "nobody", origin: .switchboard)
        let folder = harness.home.root.switchboardDir
        try Data().write(to: folder)
        _ = try? await harness.provider.switchTo(accountId: "acct-a", origin: .switchboard)
        var iterator = stream.makeAsyncIterator()
        let expected = CodeSwitchOutcome(accountId: "acct-a", configDir: URL(fileURLWithPath: dirA.path),
                                         changedBy: .switchboard, succeeded: false)
        #expect(await iterator.next() == expected)
    }
}
