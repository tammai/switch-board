import Foundation

/// Reads the per-config-dir files the statusLine wrapper writes (contract U2). [verify S6]
struct StatusLineUsageProvider: UsageProvider {
    let root: FileSystemRoot
    let clock: any WallClock

    var source: UsageSource { .statusline }

    /// The feed file Claude's statusLine wrapper writes for `configDir`, keyed by the wrapper's own rule on the
    /// standardised spelling `Pointer.write` gives Claude (contract U2.1).
    static func fileURL(root: FileSystemRoot, configDir: URL) -> URL {
        StatusLineFeed.feedFile(configDirPath: configDir.standardizedFileURL.path, root: root)
    }

    /// Every file the wrapper may have written for `configDir`: the stored text's first when there is one, then
    /// `fileURL`'s. The wrapper hashes the bytes Claude got, which are composed, decomposed or mixed depending on who
    /// set `CLAUDE_CONFIG_DIR` (Foundation file URLs give decomposed text; Orca and `$HOME` give theirs as is), so the
    /// stored text and both whole-path forms are looked up (contract U2.3).
    static func fileURLs(root: FileSystemRoot, configDir: URL, storedPath: String? = nil) -> [URL] {
        let path = configDir.standardizedFileURL.path
        // Swift compares strings by canonical equivalence, so the spellings are told apart by their bytes.
        var seen = Set<Data>()
        return ([storedPath].compactMap { $0 }
                + [path, path.precomposedStringWithCanonicalMapping, path.decomposedStringWithCanonicalMapping])
            .filter { seen.insert(Data($0.utf8)).inserted }
            .map { StatusLineFeed.feedFile(configDirPath: $0, root: root) }
    }

    /// The newest fresh reading among the candidate files; else the first `unknown` one; nil when none is there.
    func read(_ target: UsageTarget) async -> UsageSnapshot? {
        guard let configDir = target.configDir else { return nil }
        var newest: UsageSnapshot?
        var unknown: UsageSnapshot?
        for file in Self.fileURLs(root: root, configDir: configDir, storedPath: target.configDirPath) {
            guard let data = Self.boundedContents(of: file),
                  let reading = reading(data, target: target, configDir: configDir) else { continue }
            if reading.status != .fresh {
                unknown = unknown ?? reading
            } else if newest.map({ reading.fetchedAt > $0.fetchedAt }) ?? true {
                newest = reading
            }
        }
        return newest ?? unknown
    }

    /// One feed file's reading; nil when it names another config dir.
    private func reading(_ data: Data, target: UsageTarget, configDir: URL) -> UsageSnapshot? {
        let now = clock.now()
        let unknown = UsageSnapshot.unknown(accountId: target.accountId, source: .statusline, fetchedAt: now)
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return unknown }
        if let dir = object["configDir"] as? String,
           Self.normalisedPath(URL(fileURLWithPath: dir)) != Self.normalisedPath(configDir) {
            return nil
        }
        guard object["configDir"] is String, UsageFields.number(object["version"]) == 1,
              let writtenAt = UsageFields.number(object["writtenAt"]),
              writtenAt <= now.timeIntervalSince1970 + Self.allowedClockSkew,
              let limits = object["rate_limits"] as? [String: Any] else { return unknown }
        let fiveHour = (limits["five_hour"] as? [String: Any]).map(UsageFields.window)
        let sevenDay = (limits["seven_day"] as? [String: Any]).map(UsageFields.window)
        guard fiveHour?.pct != nil || sevenDay?.pct != nil else { return unknown }
        let raw = try? JSONSerialization.data(withJSONObject: limits, options: [.sortedKeys])
        return UsageSnapshot(id: nil, accountId: target.accountId, source: .statusline, fiveHourPct: fiveHour?.pct,
                             sevenDayPct: sevenDay?.pct, scopedWeekly: nil, extraUsage: nil,
                             fiveHourResetsAt: fiveHour?.resetsAt, sevenDayResetsAt: sevenDay?.resetsAt,
                             fetchedAt: Date(timeIntervalSince1970: writtenAt), status: .fresh,
                             raw: raw.flatMap(UsageSnapshot.rawText))
    }

    /// A feed file dated further ahead than this was written by a clock we can't trust.
    private static let allowedClockSkew: TimeInterval = 300

    /// Feed files are a few hundred bytes; anything far larger isn't one.
    private static let maxFileSize = 64 * 1024

    private static func normalisedPath(_ url: URL) -> String {
        var path = url.standardizedFileURL.path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path.precomposedStringWithCanonicalMapping
    }

    /// nil when nothing is at `file`; empty data (read as unknown) when something is there but isn't a readable
    /// regular file of feed size. Opened non-blocking and checked on the open descriptor, so a pipe can't block the
    /// reader even if it is swapped in between a check and the open.
    private static func boundedContents(of file: URL) -> Data? {
        let descriptor = open(file.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return errno == ENOENT ? nil : Data() }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              let data = try? handle.read(upToCount: maxFileSize + 1) else { return Data() }
        return data.count > maxFileSize ? Data() : data
    }
}
