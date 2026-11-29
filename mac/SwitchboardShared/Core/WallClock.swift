import Foundation

/// Wall-clock time and waiting; tests use a manual clock. Named so it doesn't shadow Swift's `Clock`.
public protocol WallClock: Sendable {
    /// The current time.
    func now() -> Date
    /// Waits `seconds` (throws on cancellation).
    func sleep(seconds: Double) async throws
}

/// The system clock.
public struct SystemClock: WallClock {
    /// The system clock.
    public init() {}

    public func now() -> Date { Date() }

    public func sleep(seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }
}
