import Foundation

/// Why `OrcaSync` refused to read Orca.
public enum OrcaSyncError: Error, Equatable {
    /// A `CodeProvider` runs this sync; read Orca through `CodeProvider.syncOrca`/`pollOrca` (contract K1.6).
    case ownedByCodeProvider
}

/// The token a `CodeProvider` claims an `OrcaSync` with; only its holder reads Orca through that sync.
final class OrcaSyncOwner: Sendable {}
