import Foundation
@testable import SwitchboardShared

/// The redacted Orca captures in `contract/fixtures/orca/`.
enum OrcaFixtures {
    static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // Support
        .deletingLastPathComponent() // SwitchboardTests
        .deletingLastPathComponent() // mac
        .deletingLastPathComponent() // repo
        .appendingPathComponent("contract/fixtures/orca", isDirectory: true)

    /// A fixture's bytes.
    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: folder.appendingPathComponent(name))
    }

    /// A fixture as a JSON object, to edit before handing it to the fake.
    static func object(_ name: String) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: data(name)) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return object
    }

    /// Serialises an edited fixture object.
    static func encode(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }
}

/// A fake `orca` executable inside a temp home, answering from files tests write (`Support/fake-orca`).
final class FakeOrca: @unchecked Sendable {
    /// The copied script, at the path a real install would use under the temp home.
    let executable: URL
    private let dataDir: URL

    /// Installs the fake under `<home>/Applications/Orca.app/Contents/Resources/bin/orca`.
    init(in home: TempHome) throws {
        let bin = home.url.appendingPathComponent("Applications/Orca.app/Contents/Resources/bin", isDirectory: true)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        executable = bin.appendingPathComponent("orca")
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("fake-orca")
        try FileManager.default.copyItem(at: source, to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        dataDir = bin.appendingPathComponent("fake-orca-data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
    }

    /// Scripts stdout and exit status for a command key (`status`, `account-list`, `account-select`, `version`).
    func answer(_ key: String, _ stdout: Data, exit: Int32 = 0) throws {
        try stdout.write(to: dataDir.appendingPathComponent("\(key).out"))
        try Data("\(exit)".utf8).write(to: dataDir.appendingPathComponent("\(key).exit"))
    }

    /// Scripts a command key to answer with a fixture file.
    func answer(_ key: String, fixture: String, exit: Int32 = 0) throws {
        try answer(key, OrcaFixtures.data(fixture), exit: exit)
    }

    /// Makes a command key hang without answering.
    func hang(_ key: String) throws {
        try Data().write(to: dataDir.appendingPathComponent("\(key).hang"))
    }

    /// The pid a hanging command recorded, once it started.
    func hungPid(_ key: String) -> pid_t? {
        guard let text = try? String(contentsOf: dataDir.appendingPathComponent("\(key).pid"), encoding: .utf8)
        else { return nil }
        return pid_t(text)
    }

    /// Every call's arguments, one string per call.
    var calls: [String] {
        guard let text = try? String(contentsOf: dataDir.appendingPathComponent("calls.log"), encoding: .utf8)
        else { return [] }
        return text.split(separator: "\n").map(String.init)
    }

    /// A resolver that looks for `orca` only at this fake.
    func resolver(timeout: Duration = .seconds(5), log: AppLog = AppLog(category: "test")) -> BackendResolver {
        BackendResolver(candidates: [executable], runner: TerminatingProcessRunner(), timeout: timeout, log: log)
    }

    /// An Orca backend over this fake.
    func backend(timeout: Duration = .seconds(5), log: AppLog = AppLog(category: "test")) -> OrcaBackend {
        OrcaBackend(cli: OrcaCLI(executable: executable, runner: TerminatingProcessRunner(), timeout: timeout,
                                 log: log))
    }
}

/// Collects log lines for assertions.
final class LogSink: @unchecked Sendable {
    private let box = LockedBox<[String]>([])

    /// A logger writing here.
    var log: AppLog { AppLog(category: "test") { [box] _, text in box.mutate { $0.append(text) } } }

    /// Every line logged.
    var lines: [String] { box.value }
}
