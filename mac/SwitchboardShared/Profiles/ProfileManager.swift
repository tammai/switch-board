import Foundation

/// Why a profile operation was refused.
enum ProfileError: Error, Equatable {
    /// The account id isn't a safe folder name (contract P1.2).
    case invalidAccountId
    /// A path that must be a real folder is a file or a symlink.
    case notAFolder
    /// A file-system call failed.
    case ioFailure
    /// No login in the profile: no identity or no credentials item.
    case notSignedIn
    /// The profile's `.claude.json` has a shape Switchboard doesn't know.
    case identityUnknown
    /// Another account has the same account UUID and organisation.
    case duplicate(existingAccountId: String)
    /// Another account already uses this config dir.
    case configDirInUse(accountId: String)
    /// An account with this id already exists.
    case accountExists
}

/// Adopts signed-in managed profiles into the Vault and checks profile status (contract P5).
/// The app keeps one instance, so adoptions of one account id never run at the same time.
actor ProfileManager {
    let root: FileSystemRoot
    let vault: Vault
    let keychain: any KeychainClient
    /// The environment `$USER` is read from.
    let environment: [String: String]
    let clock: any WallClock
    /// Account ids (lowercased) with an adoption under way; the actor alone can't stop interleaving at awaits.
    private var adopting: Set<String> = []

    init(root: FileSystemRoot, vault: Vault, keychain: any KeychainClient, environment: [String: String],
         clock: any WallClock) {
        self.root = root
        self.vault = vault
        self.keychain = keychain
        self.environment = environment
        self.clock = clock
    }

    private var credentials: ProfileCredentialLookup {
        ProfileCredentialLookup(keychain: keychain, home: root.home, environment: environment)
    }

    /// `missing`, `ok` (identity and credentials) or `needs_sign_in`; a Keychain error is thrown.
    func status(configDir: URL) async throws -> ProfileStatus {
        try await status(configDir: configDir) { _ in true }
    }

    /// As `status(configDir:)`, and `needs_sign_in` when another login than `account`'s is signed in (contract K5.2).
    func status(of account: Account, configDir: URL) async throws -> ProfileStatus {
        try await status(configDir: configDir) { Self.isLogin(of: account, $0) }
    }

    private func status(configDir: URL, accepts: (ProfileIdentity) -> Bool) async throws -> ProfileStatus {
        var info = stat()
        guard stat(configDir.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return .missing }
        guard case .signedIn(let identity) = ProfileIdentityReader.read(configDir: configDir), accepts(identity)
        else { return .needsSignIn }
        return try await credentials.existingService(configDir: configDir) == nil ? .needsSignIn : .ready
    }

    /// Stores the account signed in to `accountId`'s managed profile, and the profile; refuses before any write.
    /// An account left without its profile by an interrupted adoption is taken over.
    func adopt(accountId: String, label: String, shareHistory: Bool) async throws -> Account {
        let key = accountId.lowercased()
        guard adopting.insert(key).inserted else { throw ProfileError.accountExists }
        defer { adopting.remove(key) }
        return try await adoptUnguarded(accountId: accountId, label: label, shareHistory: shareHistory)
    }

    private func adoptUnguarded(accountId: String, label: String, shareHistory: Bool) async throws -> Account {
        let sharing = ProfileSharing(root: root)
        let home = try sharing.existingHome(accountId: accountId)
        let identity: ProfileIdentity
        switch ProfileIdentityReader.read(configDir: home) {
        case .signedIn(let found): identity = found
        case .notSignedIn: throw ProfileError.notSignedIn
        case .unknown: throw ProfileError.identityUnknown
        }
        let accounts = try await vault.accounts(includingRemoved: true)
        // Ids name folders on a case-insensitive file system, so they compare without case.
        let sameId = accounts.first { $0.id.lowercased() == accountId.lowercased() }
        var orphan: Account?
        if let sameId {
            // An interrupted adoption leaves its account without a profile; the retry takes it over.
            let hasProfile = try await vault.codeProfile(accountId: sameId.id) != nil
            guard sameId.id == accountId, sameId.owner == .switchboard, !hasProfile else {
                throw ProfileError.accountExists
            }
            orphan = sameId
        }
        // A login removed in Orca is history only; it never blocks adding the same login natively (contract K5.3).
        let sameLogin = accounts.filter { $0.id != sameId?.id && Self.isSameLogin($0, identity) }
        if let existing = sameLogin.first(where: { !$0.removedInOrca }) {
            throw ProfileError.duplicate(existingAccountId: existing.id)
        }
        let homeKey = Self.pathKey(home.path)
        if let user = try await vault.codeProfiles().first(where: { Self.pathKey($0.configDir) == homeKey }) {
            throw ProfileError.configDirInUse(accountId: user.accountId)
        }
        guard try await credentials.existingService(configDir: home) != nil else { throw ProfileError.notSignedIn }

        let now = clock.now()
        var account = orphan ?? Account(
            id: accountId, label: label, color: nil, email: nil, accountUuid: nil, orgUuid: nil, orgName: nil,
            plan: nil, owner: .switchboard, orcaAccountId: nil, removedInOrca: false,
            createdAt: now, updatedAt: now, orcaSyncedAt: nil)
        account.label = label
        account.email = identity.email
        account.accountUuid = identity.accountUuid
        account.orgUuid = identity.orgUuid
        account.orgName = identity.orgName
        account.updatedAt = now
        // The store keeps one account per account UUID + organisation, so the hidden row gives its UUID up first.
        for var hidden in sameLogin {
            hidden.accountUuid = nil
            hidden.updatedAt = now
            try await vault.save(hidden)
        }
        try await vault.save(account)
        try await vault.save(CodeProfile(
            accountId: accountId, configDir: home.path,
            sharedLinks: sharing.linkedNames(in: home, shareHistory: shareHistory),
            shareHistory: shareHistory, status: .ready, lastVerifiedAt: now))
        return account
    }

    /// Same account UUID and organisation, with no organisation as one value (the Vault's rule C1.4).
    private static func isSameLogin(_ account: Account, _ identity: ProfileIdentity) -> Bool {
        account.accountUuid == identity.accountUuid && (account.orgUuid ?? "") == (identity.orgUuid ?? "")
    }

    /// Whether `identity` is `account`'s login: by account UUID when stored, else (Orca gives none) by email.
    private static func isLogin(of account: Account, _ identity: ProfileIdentity) -> Bool {
        if account.accountUuid != nil { return isSameLogin(account, identity) }
        // Nothing to compare against: never `ok` on a guess.
        guard let email = account.email else { return false }
        guard email.lowercased() == identity.email?.lowercased() else { return false }
        return account.orgUuid == nil || account.orgUuid == identity.orgUuid
    }

    /// One spelling per folder: realpath (which returns the on-disk case) when it exists, no trailing slash, NFC.
    private static func pathKey(_ path: String) -> String {
        let resolved = realPath(path) ?? URL(fileURLWithPath: path).standardizedFileURL.path
        return resolved.precomposedStringWithCanonicalMapping
    }
}
