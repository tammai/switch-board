import Foundation

/// The add-account flow's outside steps; the real terminal step lives with the app's platform code.
protocol AddAccountSteps: Sendable {
    /// Opens a terminal running `CLAUDE_CONFIG_DIR=<configDir> claude` for the user to sign in.
    func openSignInTerminal(configDir: URL) async throws
    /// Reads who is signed in to the profile (normally `ProfileIdentityReader.read`).
    func readIdentity(configDir: URL) async -> IdentityReading
}

/// Why an add ended in `failed`.
enum AddAccountFailure: Sendable, Equatable {
    /// The profile home couldn't be created or shared into.
    case profileFolder
    /// The terminal step failed.
    case terminal
    /// Adoption failed for a reason other than a duplicate or a login still missing.
    case adoption
}

/// Where an add stands (contract K4.1).
enum AddAccountPhase: Sendable, Equatable {
    case idle
    case waitingForSignIn(accountId: String, configDir: URL)
    case added(Account)
    /// The login is already an account; the UI offers to rename that one.
    case refused(existingAccountId: String)
    case failed(AddAccountFailure)
    case cancelled
}

/// Adds a Switchboard-owned account: profile home, sign-in terminal, then adoption (SPEC §4, contract K4).
/// It never deletes a folder or a Keychain item: removing a profile is an approval gate.
actor AddAccountFlow {
    private let root: FileSystemRoot
    private let vault: Vault
    private let profiles: ProfileManager
    private let steps: any AddAccountSteps
    private let makeAccountId: @Sendable () -> String
    private(set) var phase = AddAccountPhase.idle
    private var label = ""
    /// Set while `start` or `check` awaits, so a second call can't interleave with it.
    private var busy = false

    init(root: FileSystemRoot, vault: Vault, profiles: ProfileManager, steps: any AddAccountSteps,
         makeAccountId: @escaping @Sendable () -> String = { UUID().uuidString }) {
        self.root = root
        self.vault = vault
        self.profiles = profiles
        self.steps = steps
        self.makeAccountId = makeAccountId
    }

    /// Creates a new profile and opens the sign-in terminal; does nothing while an add is waiting or running.
    func start(label: String) async -> AddAccountPhase {
        guard !busy, !isWaiting else { return phase }
        busy = true
        defer { busy = false }
        let accountId = makeAccountId()
        let sharing = ProfileSharing(root: root)
        let home: URL
        do {
            home = try sharing.createHome(accountId: accountId)
            let shareHistory = (try? await vault.settings().shareHistory) ?? AppSettings().shareHistory
            _ = try sharing.share(accountId: accountId, shareHistory: shareHistory)
        } catch {
            phase = .failed(.profileFolder)
            return phase
        }
        self.label = label
        do {
            try await steps.openSignInTerminal(configDir: home)
        } catch {
            phase = .failed(.terminal)
            return phase
        }
        phase = .waitingForSignIn(accountId: accountId, configDir: home)
        return phase
    }

    /// Adopts the profile once someone has signed in to it; until then the flow keeps waiting (contract K4.3).
    func check() async -> AddAccountPhase {
        guard !busy, case .waitingForSignIn(let accountId, let home) = phase else { return phase }
        busy = true
        defer { busy = false }
        // Not signed in yet, or a shape Claude may still be writing: wait.
        guard case .signedIn(let identity) = await steps.readIdentity(configDir: home) else { return phase }
        let shareHistory = (try? await vault.settings().shareHistory) ?? AppSettings().shareHistory
        let name = label.isEmpty ? identity.email ?? label : label
        do {
            let account = try await profiles.adopt(accountId: accountId, label: name, shareHistory: shareHistory)
            phase = .added(account)
        } catch ProfileError.duplicate(let existing) {
            phase = .refused(existingAccountId: existing)
        } catch ProfileError.notSignedIn, ProfileError.identityUnknown {
            // The identity file can come before the credentials item.
        } catch {
            phase = .failed(.adoption)
        }
        return phase
    }

    /// Stops waiting; the profile folder stays on disk. While a check is adopting, it can't be cancelled.
    func cancel() -> AddAccountPhase {
        if isWaiting, !busy { phase = .cancelled }
        return phase
    }

    private var isWaiting: Bool {
        if case .waitingForSignIn = phase { true } else { false }
    }
}
