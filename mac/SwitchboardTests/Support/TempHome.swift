import Foundation
@testable import SwitchboardShared

/// A fresh, empty home folder under the temp directory, removed when released; never the real home.
final class TempHome: @unchecked Sendable {
    /// The temp home folder.
    let url: URL
    /// Paths derived from the temp home.
    let root: FileSystemRoot

    init() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("switchboard-tests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        // The temp folder can sit behind /var → /private/var; resolve so paths compare equal.
        url = base.resolvingSymlinksInPath()
        let realHome = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath()
        precondition(url.path != realHome.path && !realHome.path.hasPrefix(url.path),
                     "TempHome must never be the real home")
        root = FileSystemRoot(home: url)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    /// Writes `text` to `relativePath` under the temp home, creating folders.
    @discardableResult
    func write(_ text: String, to relativePath: String) throws -> URL {
        let file = url.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        return file
    }
}
