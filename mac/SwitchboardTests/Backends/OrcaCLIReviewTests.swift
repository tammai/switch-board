import Foundation
import Testing
@testable import SwitchboardShared

/// Review round 1: Orca's error text redacted where the error is made, hung calls bounded, cancellation not stored.
@Suite struct OrcaCLIReviewTests {
    // MARK: M3 / S-02 redacted errors

    @Test func anErrorMessageCarriesNoToken() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        let message = "refused: Bearer \(OrcaSecretTests.token)"
        try orca.answer("account-select", OrcaSecretTests.errorEnvelope(message: message), exit: 1)
        do {
            try await orca.backend().select(BackendResolverTests.account(.system))
            Issue.record("select must throw")
        } catch let OrcaError.failed(_, text) {
            let text = try #require(text)
            #expect(!text.contains(OrcaSecretTests.token))
            #expect(text.hasPrefix("refused"))
        }
    }

    @Test func anUnsupportedVersionInTheStateCarriesNoToken() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        var object = try OrcaFixtures.object("status.json")
        object[path: ["result", "runtime", "appVersion"]] = OrcaSecretTests.token
        try orca.answer("status", OrcaFixtures.encode(object))
        let state = await orca.resolver().resolve(useOrca: true)
        guard case .installedNotRunning(.unsupportedVersion(let text)) = state else {
            Issue.record("expected unsupportedVersion, got \(state)")
            return
        }
        #expect(!text.contains(OrcaSecretTests.token))
    }

    // MARK: L4 cancellation is not a verdict on Orca

    @Test func aCancelledCheckKeepsTheLastState() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("status", fixture: "status.json")
        let resolver = orca.resolver()
        let running = await resolver.resolve(useOrca: true)
        try orca.hang("status")
        let task = Task { await resolver.resolve(useOrca: true) }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        #expect(await task.value == running)
        #expect(await resolver.state == running)
    }
}
