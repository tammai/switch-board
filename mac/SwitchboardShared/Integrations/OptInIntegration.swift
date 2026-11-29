import Foundation

/// Whether an integration is installed (contract I0.7).
public enum IntegrationStatus: Sendable, Equatable {
    case notInstalled
    case installed
    /// Installed, but a file no longer holds what Switchboard wrote; the reason names the file.
    case needsAttention(String)
}

/// Why an integration refused or failed; the user's files are left as they were.
public enum IntegrationError: Error, Equatable {
    /// Uninstall or apply without an install.
    case notInstalled
    /// Switchboard's block or value in `path` was changed by hand.
    case editedByHand(path: String)
    /// `path` already holds the user's own value where Switchboard would write.
    case userOwned(path: String)
    /// `path` can't be edited safely (comments, invalid JSON).
    case unsupportedFile(path: String)
    /// The pointer's content isn't a target (contract C4.2).
    case invalidPointer
    /// Editing `path` failed in SafeFS.
    case fileEdit(path: String, SafeFSError)
}

/// An opt-in edit of the user's tools: the shell, VS Code, Claude's statusLine or its hooks.
public protocol OptInIntegration: Sendable {
    /// Which integration this is.
    var name: IntegrationName { get }
    /// Installs it; a second install is a no-op.
    func install() throws
    /// Removes it, restoring each file exactly when nothing else changed.
    func uninstall() throws
    /// Its current state, read from the files.
    func status() -> IntegrationStatus
}
