import Foundation

// One `~/.switchboard/sessions/<sessionId>.json` file as F5's hook writes it (contract I4.4, SR1.2) [verify S9].
struct SessionHookFile: Equatable {
    static let maxBytes = 64 * 1024

    let sessionId: String
    let state: SessionState
    let updatedAt: Date
    let startedAt: Date?
    let cwd: String?
    let transcriptPath: String?
    // nil = System default.
    let configDir: String?
    let claudePid: Int32
    let tty: String?

    // Every valid hook file in `folder`; anything else (a symlink, a bad shape) is skipped, never guessed at.
    static func readAll(in folder: URL) -> [SessionHookFile] {
        guard isFolderNotSymlink(folder),
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
        return names.sorted().compactMap { name in
            guard name.hasSuffix(".json") else { return nil }
            return read(folder.appendingPathComponent(name), expectedId: String(name.dropLast(5)))
        }
    }

    static func read(_ file: URL, expectedId: String) -> SessionHookFile? {
        // O_NOFOLLOW and fstat on the open descriptor: a symlink or a FIFO swapped in is never followed or waited on.
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              let data = try? handle.read(upToCount: maxBytes + 1), data.count <= maxBytes,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return parse(object, expectedId: expectedId)
    }

    static func parse(_ object: [String: Any], expectedId: String) -> SessionHookFile? {
        guard integer(object["version"]) == 1,
              let sessionId = object["sessionId"] as? String, sessionId == expectedId, isSessionId(sessionId),
              let event = object["event"] as? String,
              ["SessionStart", "UserPromptSubmit", "Stop", "Notification"].contains(event),
              let stateText = object["state"] as? String, ["idle", "working", "needs_you"].contains(stateText),
              let state = SessionState(rawValue: stateText),
              let updatedAt = number(object["updatedAt"]),
              let pid = integer(object["claudePid"]), pid > 1, pid <= Int(Int32.max),
              let startedAt = optional(object, "startedAt", number),
              let cwd = optional(object, "cwd", absolutePath),
              let transcriptPath = optional(object, "transcriptPath", absolutePath),
              let configDir = optional(object, "configDir", absolutePath),
              let tty = optional(object, "tty", ttyName) else { return nil }
        return SessionHookFile(sessionId: sessionId, state: state, updatedAt: Date(timeIntervalSince1970: updatedAt),
                               startedAt: startedAt.map(Date.init(timeIntervalSince1970:)), cwd: cwd,
                               transcriptPath: transcriptPath, configDir: configDir, claudePid: Int32(pid), tty: tty)
    }

    // `.some(nil)` when the key is absent, `.some(value)` when it is valid, nil (skip the file) otherwise; an
    // explicit null is not absent.
    private static func optional<T>(_ object: [String: Any], _ key: String, _ convert: (Any) -> T?) -> T?? {
        guard let raw = object[key] else { return .some(nil) }
        guard let value = convert(raw) else { return nil }
        return .some(value)
    }

    private static func number(_ raw: Any?) -> Double? {
        guard let value = raw as? NSNumber, !isBoolean(value) else { return nil }
        let double = value.doubleValue
        return double.isFinite ? double : nil
    }

    private static func integer(_ raw: Any?) -> Int? {
        guard let double = number(raw), double == double.rounded(), abs(double) < 1e15 else { return nil }
        return Int(double)
    }

    private static func isBoolean(_ value: NSNumber) -> Bool {
        CFGetTypeID(value) == CFBooleanGetTypeID()
    }

    private static func absolutePath(_ raw: Any) -> String? {
        guard let text = raw as? String, text.hasPrefix("/") else { return nil }
        return text
    }

    private static func ttyName(_ raw: Any) -> String? {
        guard let text = raw as? String, isTTYName(text) else { return nil }
        return text
    }

    private static func isSessionId(_ text: String) -> Bool {
        (1...128).contains(text.utf8.count) && text.unicodeScalars.allSatisfy { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || scalar == "_" || scalar == "-")
        }
    }
}

func isFolderNotSymlink(_ url: URL) -> Bool {
    var info = stat()
    return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
}
