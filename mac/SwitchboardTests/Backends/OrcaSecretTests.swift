import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct OrcaSecretTests {
    // Assembled at run time so no token-like literal sits in the source.
    static let token = "sk-ant-" + "oat01-" + String(repeating: "Zq7", count: 20)

    static func errorEnvelope(message: String) throws -> Data {
        try OrcaFixtures.encode(["id": "local", "ok": false,
                                 "error": ["code": "runtime_error", "message": message],
                                 "_meta": ["runtimeId": NSNull()]] as [String: Any])
    }

    @Test func aTokenInOrcasOutputReachesNoLogAndNotTheDatabase() async throws {
        let home = try TempHome()
        try home.write(#"{"authToken":"\#(Self.token)","pid":1,"runtimeId":"r"}"#,
                       to: "Library/Application Support/orca/orca-runtime.json")
        let orca = try FakeOrca(in: home)
        let sink = LogSink()
        try orca.answer("status", Self.errorEnvelope(message: "auth failed: Bearer \(Self.token)"), exit: 1)
        try orca.answer("account-select", Self.errorEnvelope(message: "refused token=\(Self.token)"), exit: 1)
        var list = try OrcaFixtures.object("account-list.json")
        list[path: ["result", "rateLimits", "claude", "error"]] = "upstream said \(Self.token)"
        list[path: ["result", "rateLimits", "claude", "status"]] = "error"
        try orca.answer("account-list", OrcaFixtures.encode(list))

        let resolver = orca.resolver(log: sink.log)
        _ = await resolver.resolve(useOrca: true)
        let backend = orca.backend(log: sink.log)
        _ = try? await backend.select(BackendResolverTests.account(.system))

        let vault = try Vault(databaseURL: home.root.databaseFile)
        let sync = OrcaSync(vault: vault, pointer: Pointer(root: home.root), clock: FakeClock(), log: sink.log)
        _ = try await sync.sync(using: backend)

        #expect(!sink.lines.isEmpty, "failures are logged")
        for line in sink.lines { #expect(!line.contains(Self.token)) }
        let folder = home.root.databaseFile.deletingLastPathComponent()
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
            let bytes = try Data(contentsOf: folder.appendingPathComponent(name))
            #expect(bytes.range(of: Data(Self.token.utf8)) == nil, "\(name) holds the token")
        }
    }

    @Test func aTokenInAnIdentityFieldSkipsThatAccountOnly() async throws {
        let harness = try SyncHarness()
        _ = await harness.sync.apply(try SyncHarness.list {
            OrcaAccountListTests.editFirstAccount(&$0) { $0["organizationName"] = Self.token }
        })
        #expect(try await harness.account(orcaId: OrcaAccountListTests.idA) == nil)
        #expect(try await harness.account(orcaId: OrcaAccountListTests.idB) != nil)
    }

    @Test func onlyStatusListAndSelectAreEverRun() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("status", fixture: "status.json")
        try orca.answer("account-list", fixture: "account-list.json")
        try orca.answer("account-select", OrcaBackendSelectTests.okEnvelope)
        let resolver = orca.resolver()
        _ = await resolver.resolve(useOrca: true)
        let backend = await resolver.backend(for: BackendResolverTests.account(.system), useOrca: true)
        try await backend.select(BackendResolverTests.account(.system))
        let sync = OrcaSync(vault: try Vault.inMemory(), pointer: Pointer(root: home.root), clock: FakeClock())
        _ = try await sync.sync(using: orca.backend())
        let allowed = ["status --json", "account list --json", "account select --agent claude --account system --json"]
        #expect(!orca.calls.isEmpty)
        for call in orca.calls { #expect(allowed.contains(call), "unexpected orca call: \(call)") }
    }

    @Test func noBackendSourceReadsTheRuntimeFileOrAddsOrRemovesAccounts() throws {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SwitchboardShared/Backends", isDirectory: true)
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".swift") }
        #expect(!files.isEmpty)
        for file in files {
            let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
            for banned in ["orca-runtime", "authToken", "\"add\"", "\"rm\"", "\"remove\"", "SIGKILL", "kill("] {
                #expect(!text.contains(banned), "\(file) contains \(banned)")
            }
        }
    }
}
