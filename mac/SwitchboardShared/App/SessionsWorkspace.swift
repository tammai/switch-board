import AppKit
import Foundation

/// The pasteboard and Finder, as the dashboard's *Copy resume command*, *Open folder* and *Reveal transcript* use
/// them (contract D4.4); tests use a fake.
public protocol SessionsWorkspace: Sendable {
    /// Puts `text` on the general pasteboard.
    @MainActor func copy(_ text: String)
    /// Shows the folder at `path` in Finder; false when it isn't an existing folder.
    @MainActor func openFolder(_ path: String) -> Bool
    /// Selects the file at `path` in Finder; false when it isn't an existing file.
    @MainActor func revealFile(_ path: String) -> Bool
}

/// What Finder is asked to do: open a folder in a window, or select an item in its parent folder.
enum FinderTarget: Equatable {
    case open(URL)
    case select(URL)
}

// Never `NSWorkspace.open`: the paths come from hook files any local process can write, and opening an app bundle or
// a script launches it. Finder is only asked to show the item, and a package is only selected, never opened.
struct FinderSessionsWorkspace: SessionsWorkspace {
    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func openFolder(_ path: String) -> Bool {
        show(Self.folderTarget(path))
    }

    func revealFile(_ path: String) -> Bool {
        show(Self.fileTarget(path))
    }

    private func show(_ target: FinderTarget?) -> Bool {
        switch target {
        case .open(let url): return NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: url.path)
        case .select(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return true
        case nil: return false
        }
    }

    /// An absolute path to an existing folder, symlinks resolved: opened, or selected when it is a package.
    static func folderTarget(_ path: String) -> FinderTarget? {
        guard let (url, values) = resolved(path), values.isDirectory == true else { return nil }
        return values.isPackage == true ? .select(url) : .open(url)
    }

    /// An absolute path to an existing regular file, symlinks resolved: selected.
    static func fileTarget(_ path: String) -> FinderTarget? {
        guard let (url, values) = resolved(path), values.isRegularFile == true else { return nil }
        return .select(url)
    }

    private static func resolved(_ path: String) -> (URL, URLResourceValues)? {
        // realpath(3), not `resolvingSymlinksInPath`, which can stop short (knowledge/gotchas).
        guard path.hasPrefix("/"), let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        let url = URL(fileURLWithPath: String(cString: real))
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isRegularFileKey])
        else { return nil }
        return (url, values)
    }
}
