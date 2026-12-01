import Foundation
import Testing
@testable import SwitchboardShared

// Contract K1.9: the pointer repair follows System default like any other active account.
@Suite struct PointerRepairSystemDefaultTests {
    @Test func aPointerLeftAtAProfileIsRepairedToSystemDefault() async throws {
        let harness = try ProviderHarness()
        let home = try await harness.addSwitchboardAccount("acct-a")
        try await harness.provider.switchTo(accountId: "acct-a", origin: .switchboard)
        try await harness.provider.switchTo(accountId: Account.systemId, origin: .switchboard)
        try harness.pointer.write(configDir: home)

        await harness.provider.repairPointer()

        #expect(harness.pointerPath == "")
        #expect(!harness.logs.lines.contains { $0.contains("no usable profile") })
    }
}
