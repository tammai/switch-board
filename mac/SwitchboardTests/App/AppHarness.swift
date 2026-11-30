import CryptoKit
import Foundation
import Testing
@testable import SwitchboardShared

/// Records every notification instead of showing it.
final class RecordingNotifier: AppNotifier, @unchecked Sendable {
    private let box = LockedBox<[AppNotification]>([])

    var posted: [AppNotification] { box.value }

    func post(_ notification: AppNotification) async {
        box.mutate { $0.append(notification) }
    }
}

/// A login item that records what it was asked and can be made to refuse.
final class FakeLoginItem: LoginItemControlling, @unchecked Sendable {
    struct Refused: Error {}

    let requests = LockedBox<[Bool]>([])
    let refuses = LockedBox(false)

    func setEnabled(_ enabled: Bool) throws {
        requests.mutate { $0.append(enabled) }
        if refuses.value { throw Refused() }
    }
}

/// Whether the fake `orca` exists and runs.
enum FakeOrcaMode {
    case absent, notRunning, running
}

/// A temp home, fakes for every side effect and an `AppModel` built over them.
@MainActor
final class AppHarness {
    nonisolated static let orcaA = ProviderHarness.idA
    nonisolated static let orcaB = ProviderHarness.idB

    let home: TempHome
    let keychain = FakeKeychain()
    let clock = FakeClock()
    let http = FakeHTTPClient()
    let notifier = RecordingNotifier()
    let loginItem = FakeLoginItem()
    let scanner = FakeScanner()
    let signaller: FakeSignaller
    let terminals = FakeTerminals()
    let workspace = FakeWorkspace()
    let desktopApp = FakeDesktopApp()
    let logs = LogSink()
    let orca: FakeOrca?
    let model: AppModel

    init(orca mode: FakeOrcaMode = .absent, home: TempHome? = nil) throws {
        let home = try home ?? TempHome()
        self.home = home
        signaller = FakeSignaller(clock: clock)
        var candidates: [URL] = []
        if mode != .absent {
            let fake = try FakeOrca(in: home)
            try fake.answer("account-select", Data(#"{"id":"local","ok":true,"result":{}}"#.utf8))
            candidates = [fake.executable]
            orca = fake
        } else {
            orca = nil
        }
        let http = self.http
        var dependencies = AppDependencies(
            root: home.root, environment: ["USER": "someone"], keychain: keychain, orcaCandidates: candidates,
            orcaRunner: TerminatingProcessRunner(), makeHTTPClient: { _ in http }, clock: clock, scanner: scanner,
            signaller: signaller, terminals: terminals, workspace: workspace, notifier: notifier,
            loginItem: loginItem, desktopApp: desktopApp,
            logSink: { [logs] level, text in logs.log.info("\(level) \(text)") },
            timeZone: TimeZone(identifier: "UTC")!)
        dependencies.claudeCandidates = [home.root.home.appendingPathComponent(".local/bin/claude")]
        dependencies.claudeVersionTimeout = .seconds(2)
        model = AppModel(dependencies: dependencies)
        if mode != .absent { try setOrca(running: mode == .running) }
    }

    /// Orca's status: running, or installed and saying its app isn't running.
    func setOrca(running: Bool) throws {
        var object = try OrcaFixtures.object("status.json")
        var result = object["result"] as? [String: Any] ?? [:]
        var app = result["app"] as? [String: Any] ?? [:]
        app["running"] = running
        result["app"] = app
        object["result"] = result
        try orca?.answer("status", try OrcaFixtures.encode(object))
    }

    /// `orca status` fails without saying whether Orca runs (a timeout or launch failure looks the same).
    func failOrcaStatus() throws {
        try orca?.answer("status", Data(), exit: 1)
    }

    var services: AppServices {
        get throws { try #require(model.services) }
    }

    var vault: Vault {
        get throws { try services.vault }
    }

    /// Stores a Switchboard-owned account with a profile folder under the managed profiles folder.
    @discardableResult
    func addAccount(_ id: String, label: String, plan: String? = "pro") async throws -> URL {
        let dir = home.root.profilesDir.appendingPathComponent("\(id)/home", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let now = clock.now()
        let vault = try vault
        try await vault.save(Account(id: id, label: label, color: "#F97316", email: nil, accountUuid: "uuid-\(id)",
                                     orgUuid: nil, orgName: nil, plan: plan, owner: .switchboard, orcaAccountId: nil,
                                     removedInOrca: false, createdAt: now, updatedAt: now, orcaSyncedAt: nil))
        try await vault.save(CodeProfile(accountId: id, configDir: dir.path, sharedLinks: [], shareHistory: false,
                                         status: .ready, lastVerifiedAt: nil))
        return dir
    }

    /// Orca's account list with homes inside the temp home, selecting `orcaId` (nil = System default).
    func answerOrcaList(selecting orcaId: String?, exit: Int32 = 0) throws {
        try AppHarnessListWriter(home: home, orca: try #require(orca)).answer(selecting: orcaId, exit: exit)
    }

    /// Orca's profile home for an Orca account id, as `answerOrcaList` lists it.
    func orcaHome(_ orcaId: String) -> URL {
        home.url.appendingPathComponent("orca-profiles/\(orcaId)/home")
    }

    /// A native switch to `accountId` that Orca never got, as `CodeProvider` stores one.
    func storePendingNativeSwitch(to accountId: String) async throws {
        let vault = try vault
        try await vault.save(ActiveState(surface: .code, accountId: accountId, since: clock.now(),
                                         changedBy: .switchboard))
        try await vault.append(SwitchEvent(id: UUID().uuidString, occurredAt: clock.now(), surface: .code,
                                           via: .native, fromAccountId: nil, toAccountId: accountId,
                                           result: .succeeded, restarted: 0, keptRunning: 0, error: nil))
    }

    var orcaSelectCalls: [String] {
        (orca?.calls ?? []).filter { $0.hasPrefix("account select") }
    }

    /// Writes a statusLine feed file for `configDir` with the given 5-hour figure, fresh at the clock's time.
    func writeFeed(configDir: URL?, fiveHour: Double, sevenDay: Double = 10) throws {
        let dir = configDir ?? home.root.claudeDefaultDir
        let object: [String: Any] = [
            "version": 1, "configDir": dir.path, "writtenAt": clock.now().timeIntervalSince1970,
            "rate_limits": [
                "five_hour": ["used_percentage": fiveHour, "resets_at": clock.now().timeIntervalSince1970 + 3_600],
                "seven_day": ["used_percentage": sevenDay, "resets_at": clock.now().timeIntervalSince1970 + 86_400]
            ]
        ]
        let file = StatusLineUsageProvider.fileURL(root: home.root, configDir: dir)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: object).write(to: file)
    }

    /// Claude's default credentials item with a token that expires in an hour.
    func seedDefaultCredentials(token: String) {
        let expires = Int((clock.now().timeIntervalSince1970 + 3_600) * 1_000)
        let json = #"{"claudeAiOauth":{"accessToken":"\#(token)","expiresAt":\#(expires)}}"#
        keychain.seed(service: ClaudeKeychainNaming.defaultService, account: "someone", data: Data(json.utf8))
    }

    /// Every file and folder under the home, except Switchboard's own folders and the fake `orca`'s.
    func snapshotOutsideOwnFolders() throws -> [String: String] {
        let excluded = ["Library/Application Support/Switchboard", ".switchboard", "Applications/Orca.app"]
        var result: [String: String] = [:]
        let base = home.url.path + "/"
        guard let walker = FileManager.default.enumerator(atPath: home.url.path) else { return [:] }
        while let relative = walker.nextObject() as? String {
            if excluded.contains(where: { relative == $0 || relative.hasPrefix($0 + "/") }) { continue }
            let path = base + relative
            let attributes = try FileManager.default.attributesOfItem(atPath: path)
            let type = attributes[.type] as? FileAttributeType
            let mode = (attributes[.posixPermissions] as? Int).map { String($0, radix: 8) } ?? "?"
            if type == .typeRegular {
                let digest = SHA256.hash(data: try Data(contentsOf: URL(fileURLWithPath: path)))
                result[relative] = "file \(mode) " + digest.map { String(format: "%02x", $0) }.joined()
            } else if type == .typeSymbolicLink {
                result[relative] = "link " + (try FileManager.default.destinationOfSymbolicLink(atPath: path))
            } else {
                result[relative] = "dir \(mode)"
            }
        }
        return result
    }
}
