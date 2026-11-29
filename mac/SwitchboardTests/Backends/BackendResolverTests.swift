import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct BackendResolverTests {
    // MARK: AC-001 states

    @Test func settingOffIsOffWithoutRunningOrca() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("status", fixture: "status.json")
        let state = await orca.resolver().resolve(useOrca: false)
        #expect(state == .off)
        #expect(orca.calls.isEmpty)
    }

    @Test func noExecutableIsNotInstalled() async throws {
        let home = try TempHome()
        let missing = home.url.appendingPathComponent("Applications/Orca.app/Contents/Resources/bin/orca")
        let resolver = BackendResolver(candidates: [missing])
        #expect(await resolver.resolve(useOrca: true) == .notInstalled)
    }

    @Test func aNonExecutableFileIsNotInstalled() async throws {
        let home = try TempHome()
        let file = try home.write("not a program", to: "Applications/Orca.app/Contents/Resources/bin/orca")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        #expect(await BackendResolver(candidates: [file]).resolve(useOrca: true) == .notInstalled)
    }

    @Test func theFixtureStatusIsRunningWithPolling() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("status", fixture: "status.json")
        let resolver = orca.resolver()
        let state = await resolver.resolve(useOrca: true)
        guard case .running(let runtime) = state else {
            Issue.record("expected running, got \(state)")
            return
        }
        #expect(runtime.version.description == "1.4.281")
        #expect(runtime.changeSignal == .polling)
        #expect(runtime.executable == orca.executable)
        #expect(await resolver.state == state)
        #expect(orca.calls == ["status --json"])
    }

    @Test func defaultCandidatesAreTheAppBundleThenTheUserApplicationsFolder() throws {
        let home = try TempHome()
        let candidates = BackendResolver.defaultCandidates(root: home.root).map(\.path)
        #expect(candidates == ["/Applications/Orca.app/Contents/Resources/bin/orca",
                               home.url.path + "/Applications/Orca.app/Contents/Resources/bin/orca"])
    }

    // MARK: AC-002 fail safe

    static let statusVariants: [(String, @Sendable (inout [String: Any]) -> Void)] = [
        ("app not running", { $0[path: ["result", "app", "running"]] = false }),
        ("runtime unreachable", { $0[path: ["result", "runtime", "reachable"]] = false }),
        ("older version", { $0[path: ["result", "runtime", "appVersion"]] = "1.4.280" }),
        ("unparsable version", { $0[path: ["result", "runtime", "appVersion"]] = "next" }),
        ("missing version", { $0[path: ["result", "runtime", "appVersion"]] = nil }),
        ("mistyped running", { $0[path: ["result", "app", "running"]] = "yes" }),
        ("missing app", { $0[path: ["result", "app"]] = nil }),
        ("ok false", { $0["ok"] = false })
    ]

    @Test(arguments: 0..<statusVariants.count)
    func aStatusThatIsNotFullyRunningIsInstalledNotRunning(_ index: Int) async throws {
        let (name, edit) = Self.statusVariants[index]
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        var object = try OrcaFixtures.object("status.json")
        edit(&object)
        try orca.answer("status", OrcaFixtures.encode(object))
        let state = await orca.resolver().resolve(useOrca: true)
        guard case .installedNotRunning = state else {
            Issue.record("\(name): expected installedNotRunning, got \(state)")
            return
        }
    }

    @Test func aNewerVersionIsStillRunning() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        var object = try OrcaFixtures.object("status.json")
        object[path: ["result", "runtime", "appVersion"]] = "1.10.0"
        try orca.answer("status", OrcaFixtures.encode(object))
        guard case .running = await orca.resolver().resolve(useOrca: true) else {
            Issue.record("1.10.0 >= 1.4.281 must be running")
            return
        }
    }

    @Test func aNonZeroExitIsInstalledNotRunningEvenWithAnOkEnvelope() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("status", fixture: "status.json", exit: 1)
        guard case .installedNotRunning = await orca.resolver().resolve(useOrca: true) else {
            Issue.record("exit 1 must not be running")
            return
        }
    }

    @Test func anErrorEnvelopeIsInstalledNotRunningWithItsCode() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("status", fixture: "error.invalid-argument.json", exit: 1)
        let state = await orca.resolver().resolve(useOrca: true)
        guard case .installedNotRunning(.failed(let code, _)) = state else {
            Issue.record("expected failed, got \(state)")
            return
        }
        #expect(code == "invalid_argument")
    }

    @Test func nonJSONOutputIsInstalledNotRunning() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("status", Data("Orca is starting…\n".utf8))
        #expect(await orca.resolver().resolve(useOrca: true) == .installedNotRunning(.unparsable))
    }

    @Test func aStateThatWasRunningDropsToInstalledNotRunningOnTheNextCheck() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("status", fixture: "status.json")
        let resolver = orca.resolver()
        guard case .running = await resolver.resolve(useOrca: true) else {
            Issue.record("first check must be running")
            return
        }
        try orca.answer("status", Data(), exit: 1)
        guard case .installedNotRunning = await resolver.resolve(useOrca: true) else {
            Issue.record("second check must drop")
            return
        }
    }

    // MARK: AC-004 routing

    static func account(_ owner: AccountOwner, orcaId: String? = nil) -> Account {
        let now = Date(timeIntervalSince1970: 1_764_400_000)
        return Account(id: owner == .system ? Account.systemId : UUID().uuidString, label: "A", color: nil,
                       email: nil, accountUuid: nil, orgUuid: nil, orgName: nil, plan: nil, owner: owner,
                       orcaAccountId: orcaId, removedInOrca: false, createdAt: now, updatedAt: now,
                       orcaSyncedAt: nil)
    }

    @Test func orcaRunningRoutesOrcaOwnedAndSystemDefaultThroughOrca() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("status", fixture: "status.json")
        let resolver = orca.resolver()
        let orcaOwned = await resolver.backend(
            for: Self.account(.orca, orcaId: "00000000-0000-4000-8000-000000000003"), useOrca: true)
        let system = await resolver.backend(for: Self.account(.system), useOrca: true)
        let own = await resolver.backend(for: Self.account(.switchboard), useOrca: true)
        #expect(orcaOwned.via == .orca)
        #expect(system.via == .orca)
        #expect(own.via == .native)
        #expect(orca.calls == ["status --json", "status --json", "status --json"])
    }

    @Test func orcaNotRunningRoutesEverythingNatively() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("status", Data(), exit: 1)
        let resolver = orca.resolver()
        for owner in [AccountOwner.orca, .system, .switchboard] {
            let account = Self.account(owner, orcaId: "00000000-0000-4000-8000-000000000003")
            let backend = await resolver.backend(for: account, useOrca: true)
            #expect(backend.via == .native)
        }
    }

    @Test func settingOffRoutesNativelyWithoutRunningOrca() async throws {
        let home = try TempHome()
        let orca = try FakeOrca(in: home)
        try orca.answer("status", fixture: "status.json")
        let backend = await orca.resolver().backend(for: Self.account(.system), useOrca: false)
        #expect(backend.via == .native)
        #expect(orca.calls.isEmpty)
    }

    @Test func nativeSelectDoesNothing() async throws {
        try await NativeBackend().select(Self.account(.switchboard))
    }
}

extension Dictionary where Key == String, Value == Any {
    /// Reads or writes a nested value; writing nil removes the key.
    subscript(path path: [String]) -> Any? {
        get {
            var current: Any? = self
            for key in path { current = (current as? [String: Any])?[key] }
            return current
        }
        set {
            guard let first = path.first else { return }
            if path.count == 1 {
                self[first] = newValue
                return
            }
            var child = self[first] as? [String: Any] ?? [:]
            child[path: Array(path.dropFirst())] = newValue
            self[first] = child
        }
    }
}
