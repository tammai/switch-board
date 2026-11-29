import Foundation

// SIGINT, up to 5 s, SIGTERM, up to 5 s, then give up: never SIGKILL (contract SR3.4).
enum GracefulExit {
    static let grace: TimeInterval = 5
    static let poll: TimeInterval = 0.25

    // Whether `pid` is gone at the end.
    static func stop(_ pid: Int32, signaller: any ProcessSignaller, clock: any WallClock) async -> Bool {
        for signal in GracefulSignal.allCases {
            guard signaller.send(signal, to: pid) else { return !signaller.isAlive(pid) }
            if await exited(pid, signaller: signaller, clock: clock) { return true }
        }
        return false
    }

    private static func exited(_ pid: Int32, signaller: any ProcessSignaller, clock: any WallClock) async -> Bool {
        let start = clock.now()
        while clock.now().timeIntervalSince(start) < grace {
            if !signaller.isAlive(pid) { return true }
            do { try await clock.sleep(seconds: poll) } catch { break }
        }
        return !signaller.isAlive(pid)
    }
}
