import Foundation

/// What carries out the backend half of a Claude Code switch, before the pointer write (contract B3).
public protocol CodeBackend: Sendable {
    /// How the switch is logged.
    var via: SwitchVia { get }
    /// Selects `account` in the backend; throws when the switch must not go ahead.
    func select(_ account: Account) async throws
}

/// No Orca: the pointer write is the whole switch, so there is nothing to select.
public struct NativeBackend: CodeBackend {
    /// The native backend.
    public init() {}

    public var via: SwitchVia { .native }

    public func select(_ account: Account) async throws {}
}

/// Orca's CLI: selects Orca-owned accounts and System default, and reads Orca's accounts.
public struct OrcaBackend: CodeBackend {
    let cli: OrcaCLI

    /// A backend over `cli`.
    public init(cli: OrcaCLI) {
        self.cli = cli
    }

    public var via: SwitchVia { .orca }

    /// Runs `orca account select --agent claude --account <id|system> --json`; any failure throws (contract B3.2).
    public func select(_ account: Account) async throws {
        let target: String
        switch account.owner {
        case .system:
            target = "system"
        case .orca:
            // Always the id: an email can name several accounts. A UUID can't be read as a flag or as `system`.
            guard let id = account.orcaAccountId, UUID(uuidString: id) != nil else { throw OrcaError.refused }
            target = id
        case .switchboard:
            throw OrcaError.refused
        }
        _ = try await cli.run(["account", "select", "--agent", "claude", "--account", target, "--json"])
    }

    /// Reads and parses the unfiltered `orca account list --json`.
    public func accountList() async throws -> OrcaAccountList {
        let stdout = try await cli.run(["account", "list", "--json"])
        do {
            return try OrcaAccountList.parse(stdout)
        } catch {
            cli.log.error("orca account list: the output doesn't have the expected shape; nothing applied")
            throw error
        }
    }
}
