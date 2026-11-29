import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct OrcaBackendSelectTests {
    static let orcaId = "00000000-0000-4000-8000-000000000003"
    static let okEnvelope = Data(#"{"id":"x","ok":true,"result":{},"_meta":{"runtimeId":null}}"#.utf8)

    @Test func selectingAnOrcaAccountPassesItsOrcaIdOnly() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("account-select", Self.okEnvelope)
        var account = BackendResolverTests.account(.orca, orcaId: Self.orcaId)
        account.email = "user2@example.com"
        try await orca.backend().select(account)
        #expect(orca.calls == ["account select --agent claude --account \(Self.orcaId) --json"])
    }

    @Test func selectingSystemDefaultPassesSystem() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("account-select", Self.okEnvelope)
        try await orca.backend().select(BackendResolverTests.account(.system))
        #expect(orca.calls == ["account select --agent claude --account system --json"])
    }

    @Test func selectRunsExactArgv() async throws {
        let runner = FakeProcessRunner()
        let executable = URL(fileURLWithPath: "/fake/orca")
        let argv = ["account", "select", "--agent", "claude", "--account", Self.orcaId, "--json"]
        runner.respond(to: executable.path, argv,
                       with: ProcessResult(exitCode: 0, stdout: Self.okEnvelope, stderr: Data()))
        let backend = OrcaBackend(cli: OrcaCLI(executable: executable, runner: runner))
        try await backend.select(BackendResolverTests.account(.orca, orcaId: Self.orcaId))
        #expect(runner.recordedCalls.map(\.arguments) == [argv])
    }

    @Test func anErrorEnvelopeThrowsItsCodeAndMessage() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("account-select", fixture: "error.invalid-argument.json", exit: 1)
        do {
            try await orca.backend().select(BackendResolverTests.account(.orca, orcaId: Self.orcaId))
            Issue.record("select must throw")
        } catch let OrcaError.failed(code, message) {
            #expect(code == "invalid_argument")
            #expect(message?.isEmpty == false)
        }
    }

    @Test func aNonZeroExitWithAnOkEnvelopeThrows() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("account-select", Self.okEnvelope, exit: 2)
        await #expect(throws: OrcaError.self) {
            try await orca.backend().select(BackendResolverTests.account(.orca, orcaId: Self.orcaId))
        }
    }

    @Test func okFalseWithExitZeroThrows() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("account-select", fixture: "error.invalid-argument.json", exit: 0)
        await #expect(throws: OrcaError.self) {
            try await orca.backend().select(BackendResolverTests.account(.orca, orcaId: Self.orcaId))
        }
    }

    @Test func nonJSONOutputThrowsUnparsable() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("account-select", Data("selected\n".utf8))
        await #expect(throws: OrcaError.unparsable) {
            try await orca.backend().select(BackendResolverTests.account(.orca, orcaId: Self.orcaId))
        }
    }

    @Test(arguments: ["--help", "user2@example.com", "", "00000000-0000-4000-8000-00000000000Z", "system",
                      "-00000000-0000-4000-8000-000000000003"])
    func anIdThatIsNotAUUIDIsRefusedWithoutRunningOrca(_ orcaId: String) async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("account-select", Self.okEnvelope)
        await #expect(throws: OrcaError.refused) {
            try await orca.backend().select(BackendResolverTests.account(.orca, orcaId: orcaId))
        }
        #expect(orca.calls.isEmpty)
    }

    @Test func anOrcaAccountWithoutAnIdIsRefused() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        await #expect(throws: OrcaError.refused) {
            try await orca.backend().select(BackendResolverTests.account(.orca, orcaId: nil))
        }
        #expect(orca.calls.isEmpty)
    }

    @Test func aSwitchboardOwnedAccountIsRefusedWithoutRunningOrca() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("account-select", Self.okEnvelope)
        await #expect(throws: OrcaError.refused) {
            try await orca.backend().select(BackendResolverTests.account(.switchboard, orcaId: Self.orcaId))
        }
        #expect(orca.calls.isEmpty)
    }
}
