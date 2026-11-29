import Foundation
@testable import SwitchboardShared

/// A value shared with `@Sendable` closures in tests.
final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    /// The current value.
    var value: Value { lock.withLock { stored } }

    /// Mutates the value under the lock.
    func mutate(_ body: (inout Value) -> Void) { lock.withLock { body(&stored) } }
}

/// In-memory Keychain: answers seeded items for an exact service + account and records every lookup.
final class FakeKeychain: KeychainClient, @unchecked Sendable {
    private let items: LockedBox<[String: Data]> = LockedBox([:])
    private let lookups: LockedBox<[(service: String, account: String)]> = LockedBox([])
    private let secretReads: LockedBox<[(service: String, account: String)]> = LockedBox([])
    private let failure: LockedBox<Int32?> = LockedBox(nil)

    /// Seeds an item, as if Claude Code had stored it.
    func seed(service: String, account: String, data: Data) {
        items.mutate { $0[Self.key(service, account)] = data }
    }

    /// Makes every later lookup throw a Keychain error with `status`.
    func fail(with status: Int32) {
        failure.mutate { $0 = status }
    }

    /// Every (service, account) asked for, by data read or existence query, in order.
    var recordedLookups: [(service: String, account: String)] { lookups.value }

    /// Only the lookups that returned secret data.
    var recordedSecretReads: [(service: String, account: String)] { secretReads.value }

    func readGenericPassword(service: String, account: String) async throws -> SecretValue? {
        lookups.mutate { $0.append((service, account)) }
        secretReads.mutate { $0.append((service, account)) }
        if let status = failure.value { throw KeychainError(status: status) }
        return items.value[Self.key(service, account)].map(SecretValue.init)
    }

    func itemExists(service: String, account: String) async throws -> Bool {
        lookups.mutate { $0.append((service, account)) }
        if let status = failure.value { throw KeychainError(status: status) }
        return items.value[Self.key(service, account)] != nil
    }

    private static func key(_ service: String, _ account: String) -> String { service + "\u{0}" + account }
}

/// Scripted process runner: answers by executable + arguments and records every call.
final class FakeProcessRunner: ProcessRunner, @unchecked Sendable {
    /// One recorded call.
    struct Call: Equatable, Sendable {
        let executable: String
        let arguments: [String]
        let environment: [String: String]?
    }

    private let responses: LockedBox<[String: ProcessResult]> = LockedBox([:])
    private let calls: LockedBox<[Call]> = LockedBox([])

    /// Scripts the result for an exact command line; unscripted calls exit 127.
    func respond(to executable: String, _ arguments: [String], with result: ProcessResult) {
        responses.mutate { $0[Self.key(executable, arguments)] = result }
    }

    /// Every call made, in order.
    var recordedCalls: [Call] { calls.value }

    func run(_ executable: URL, arguments: [String], environment: [String: String]?) async throws -> ProcessResult {
        calls.mutate { $0.append(Call(executable: executable.path, arguments: arguments, environment: environment)) }
        return responses.value[Self.key(executable.path, arguments)]
            ?? ProcessResult(exitCode: 127, stdout: Data(), stderr: Data("not scripted".utf8))
    }

    private static func key(_ executable: String, _ arguments: [String]) -> String {
        ([executable] + arguments).joined(separator: "\u{0}")
    }
}

/// Scripted HTTP client: answers by URL and records every request; unscripted URLs throw.
final class FakeHTTPClient: HTTPClient, @unchecked Sendable {
    struct Unscripted: Error {}

    private let responses: LockedBox<[URL: HTTPResponse]> = LockedBox([:])
    private let requests: LockedBox<[HTTPRequest]> = LockedBox([])

    /// Scripts the response for a URL.
    func respond(to url: URL, with response: HTTPResponse) { responses.mutate { $0[url] = response } }

    /// Every request sent, in order.
    var recordedRequests: [HTTPRequest] { requests.value }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        requests.mutate { $0.append(request) }
        guard let response = responses.value[request.url] else { throw Unscripted() }
        return response
    }
}

/// Manual clock: `now()` moves only through `advance(by:)`; `sleep` advances instantly.
final class FakeClock: WallClock, @unchecked Sendable {
    private let current: LockedBox<Date>

    init(_ start: Date = Date(timeIntervalSince1970: 1_764_400_000)) { current = LockedBox(start) }

    /// Moves the clock forward.
    func advance(by seconds: TimeInterval) { current.mutate { $0 += seconds } }

    func now() -> Date { current.value }

    func sleep(seconds: Double) async throws { advance(by: seconds) }
}
