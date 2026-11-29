import Foundation
@testable import SwitchboardShared

/// A process runner that runs the fake `orca`, and runs a hook right after an `account select` returns.
final class HookRunner: ProcessRunner, @unchecked Sendable {
    private let inner = TerminatingProcessRunner()
    /// Runs after each `orca account select`; sees the pointer as it was when Orca answered.
    let afterSelect = LockedBox<(@Sendable () async -> Void)?>(nil)

    func run(_ executable: URL, arguments: [String], environment: [String: String]?) async throws -> ProcessResult {
        let result = try await inner.run(executable, arguments: arguments, environment: environment)
        if arguments.starts(with: ["account", "select"]), let hook = afterSelect.value { await hook() }
        return result
    }
}

/// A temp home, Vault, fake Keychain, optional fake `orca` and a `CodeProvider` wired together.
struct ProviderHarness {
    static let idA = "00000000-0000-4000-8000-000000000003"
    static let idB = "00000000-0000-4000-8000-000000000002"

    let home: TempHome
    let vault: Vault
    let keychain = FakeKeychain()
    let clock = FakeClock()
    let logs = LogSink()
    let orca: FakeOrca?
    let runner = HookRunner()
    let profiles: ProfileManager
    let sync: OrcaSync
    let provider: CodeProvider

    /// `orcaInstalled` puts the fake `orca` in the temp home; `orcaRunning` makes its status say running.
    init(orcaInstalled: Bool = false, orcaRunning: Bool = false, vault: Vault? = nil, home: TempHome? = nil) throws {
        let home = try home ?? TempHome()
        let vault = try vault ?? Vault.inMemory()
        self.home = home
        self.vault = vault
        var candidates: [URL] = []
        if orcaInstalled || orcaRunning {
            let fake = try FakeOrca(in: home)
            if orcaRunning {
                try fake.answer("status", fixture: "status.json")
            } else {
                try fake.answer("status", Data(), exit: 1)
            }
            try fake.answer("account-select", Data(#"{"id":"local","ok":true,"result":{}}"#.utf8))
            candidates = [fake.executable]
            orca = fake
        } else {
            orca = nil
        }
        let resolver = BackendResolver(candidates: candidates, runner: runner, log: logs.log)
        profiles = ProfileManager(root: home.root, vault: vault, keychain: keychain,
                                  environment: ["USER": "someone"], clock: clock)
        sync = OrcaSync(vault: vault, pointer: Pointer(root: home.root), clock: clock, log: logs.log)
        provider = CodeProvider(root: home.root, vault: vault, resolver: resolver, profiles: profiles, clock: clock,
                                log: logs.log)
    }

    var pointer: Pointer { Pointer(root: home.root) }

    /// The pointer's path, "" for System default, nil when invalid.
    var pointerPath: String? {
        switch pointer.read() {
        case .systemDefault: ""
        case .profile(let url): url.path
        case .invalid: nil
        }
    }

    /// A stored Switchboard-owned account with a managed profile home; returns the home.
    @discardableResult
    func addSwitchboardAccount(_ id: String, accountUuid: String? = nil, orgUuid: String? = nil,
                               email: String? = nil) async throws -> URL {
        let dir = try ProfileSharing(root: home.root).createHome(accountId: id)
        let now = clock.now()
        try await vault.save(Account(id: id, label: id, color: nil, email: email ?? "\(id)@example.com",
                                     accountUuid: accountUuid ?? "uuid-\(id)", orgUuid: orgUuid, orgName: nil,
                                     plan: nil, owner: .switchboard, orcaAccountId: nil, removedInOrca: false,
                                     createdAt: now, updatedAt: now, orcaSyncedAt: nil))
        try await vault.save(CodeProfile(accountId: id, configDir: dir.path, sharedLinks: [], shareHistory: false,
                                         status: .ready, lastVerifiedAt: now))
        return dir
    }

    /// Writes the identity Claude Code leaves in a profile after a login, and its credentials item.
    func signIn(_ dir: URL, accountUuid: String, orgUuid: String? = nil, email: String,
                withCredentials: Bool = true) throws {
        var account: [String: Any] = ["accountUuid": accountUuid, "emailAddress": email]
        if let orgUuid { account["organizationUuid"] = orgUuid }
        try JSONSerialization.data(withJSONObject: ["oauthAccount": account])
            .write(to: dir.appendingPathComponent(".claude.json"))
        if withCredentials {
            keychain.seed(service: ClaudeKeychainNaming.service(forConfigDir: dir.path), account: "someone",
                          data: fakeCredentialBytes())
        }
    }

    /// Orca's home for an Orca account id, inside the temp home.
    func orcaHome(_ orcaId: String) -> URL {
        home.url.appendingPathComponent("orca-profiles/\(orcaId)/home", isDirectory: true)
    }

    /// The Orca account list fixture with homes inside the temp home and the given host selection (nil = System).
    func orcaListData(selecting orcaId: String?, accounts ids: [String] = [idA, idB]) throws -> Data {
        var object = try OrcaFixtures.object("account-list.json")
        var result = object["result"] as? [String: Any] ?? [:]
        var claude = result["claude"] as? [String: Any] ?? [:]
        let listed = (claude["accounts"] as? [[String: Any]] ?? []).filter { ids.contains($0["id"] as? String ?? "") }
        claude["accounts"] = listed.map { entry -> [String: Any] in
            var entry = entry
            entry["home"] = orcaHome(entry["id"] as? String ?? "").path
            return entry
        }
        let selection: Any = orcaId ?? NSNull()
        claude["activeAccountId"] = selection
        claude["activeAccountIdsByRuntime"] = ["host": selection, "wsl": [String: Any]()]
        result["claude"] = claude
        object["result"] = result
        return try OrcaFixtures.encode(object)
    }

    /// Lists Orca's two accounts through OrcaSync (its baseline selection) and creates their homes.
    func listOrcaAccounts(selecting orcaId: String? = nil) async throws {
        for id in [Self.idA, Self.idB] {
            try FileManager.default.createDirectory(at: orcaHome(id), withIntermediateDirectories: true)
        }
        let data = try orcaListData(selecting: orcaId)
        try orca?.answer("account-list", data)
        _ = await sync.apply(try OrcaAccountList.parse(data))
    }

    /// The Switchboard id of an Orca account.
    func accountId(orcaId: String) async throws -> String {
        let account = try await vault.accounts(includingRemoved: true).first { $0.orcaAccountId == orcaId }
        guard let account else { throw CocoaError(.fileNoSuchFile) }
        return account.id
    }

    /// Code events, oldest first.
    func codeEvents() async throws -> [SwitchEvent] {
        try await vault.recentSwitchEvents(limit: 200).filter { $0.surface == .code }.reversed()
    }

    /// Orca `account select` calls the fake recorded, by account argument.
    var orcaSelects: [String] {
        (orca?.calls ?? []).filter { $0.hasPrefix("account select") }.map { call in
            let parts = call.split(separator: " ")
            guard let index = parts.firstIndex(of: "--account"), index + 1 < parts.count else { return "" }
            return String(parts[index + 1])
        }
    }
}
