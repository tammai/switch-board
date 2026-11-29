import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct ProfileSharingTests {
    /// A temp home whose `~/.claude` holds every shared name.
    private func homeWithSharedSetup() throws -> TempHome {
        let home = try TempHome()
        for folder in ["skills", "agents", "commands", "plugins", "projects"] {
            try home.write("x", to: ".claude/\(folder)/keep.md")
        }
        try home.write("{\"theme\":\"dark\"}", to: ".claude/settings.json")
        try home.write("# rules", to: ".claude/CLAUDE.md")
        return home
    }

    private func linkTarget(_ url: URL) -> String? {
        try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
    }

    @Test func missingTargetsBecomeLinksToTheSharedSetup() throws {
        let home = try homeWithSharedSetup()
        let sharing = ProfileSharing(root: home.root)
        let profile = try sharing.createHome(accountId: "a")

        let outcomes = try sharing.share(accountId: "a", shareHistory: false)

        let names = ["skills", "agents", "commands", "plugins", "settings.json", "CLAUDE.md"]
        #expect(outcomes.map(\.name) == names)
        #expect(outcomes.allSatisfy { $0.outcome == .linked })
        for name in names {
            #expect(linkTarget(profile.appendingPathComponent(name)) == home.root.claudeDefaultDir
                .appendingPathComponent(name).path)
        }
        #expect(linkTarget(profile.appendingPathComponent("projects")) == nil)
    }

    @Test func projectsIsSharedOnlyWithShareHistory() throws {
        let home = try homeWithSharedSetup()
        let sharing = ProfileSharing(root: home.root)
        let profile = try sharing.createHome(accountId: "a")

        let outcomes = try sharing.share(accountId: "a", shareHistory: true)

        #expect(outcomes.last?.name == "projects")
        #expect(outcomes.last?.outcome == .linked)
        #expect(linkTarget(profile.appendingPathComponent("projects")) == home.root.claudeDefaultDir
            .appendingPathComponent("projects").path)
    }

    @Test func anEmptyFolderIsReplacedByALink() throws {
        let home = try homeWithSharedSetup()
        let sharing = ProfileSharing(root: home.root)
        let profile = try sharing.createHome(accountId: "a")
        try FileManager.default.createDirectory(at: profile.appendingPathComponent("skills"),
                                                withIntermediateDirectories: false)

        let outcomes = try sharing.share(accountId: "a", shareHistory: false)

        #expect(outcomes.first { $0.name == "skills" }?.outcome == .linked)
        #expect(linkTarget(profile.appendingPathComponent("skills")) != nil)
    }

    @Test func aMatchingLinkIsAlreadyLinked() throws {
        let home = try homeWithSharedSetup()
        let sharing = ProfileSharing(root: home.root)
        _ = try sharing.createHome(accountId: "a")
        _ = try sharing.share(accountId: "a", shareHistory: false)

        let again = try sharing.share(accountId: "a", shareHistory: false)

        #expect(again.allSatisfy { $0.outcome == .alreadyLinked })
    }

    @Test func anythingAlreadyThereIsUserOwnedAndLeftExactlyAsItIs() throws {
        let home = try homeWithSharedSetup()
        let sharing = ProfileSharing(root: home.root)
        let profile = try sharing.createHome(accountId: "a")
        let manager = FileManager.default
        try Data("mine".utf8).write(to: profile.appendingPathComponent("settings.json"))
        try manager.createDirectory(at: profile.appendingPathComponent("skills"), withIntermediateDirectories: false)
        try Data("own".utf8).write(to: profile.appendingPathComponent("skills/own.md"))
        let other = home.url.appendingPathComponent("other", isDirectory: true)
        try manager.createDirectory(at: other, withIntermediateDirectories: false)
        try manager.createSymbolicLink(atPath: profile.appendingPathComponent("agents").path,
                                       withDestinationPath: other.path)
        try manager.createSymbolicLink(atPath: profile.appendingPathComponent("commands").path,
                                       withDestinationPath: home.url.appendingPathComponent("gone").path)
        try Data().write(to: profile.appendingPathComponent("CLAUDE.md"))
        let before = treeSnapshot(profile)

        let outcomes = try sharing.share(accountId: "a", shareHistory: false)

        let byName = Dictionary(uniqueKeysWithValues: outcomes.map { ($0.name, $0.outcome) })
        #expect(byName["settings.json"] == .userOwned)
        #expect(byName["skills"] == .userOwned)
        #expect(byName["agents"] == .userOwned)
        #expect(byName["commands"] == .userOwned)
        #expect(byName["CLAUDE.md"] == .userOwned)
        #expect(byName["plugins"] == .linked)
        var after = treeSnapshot(profile)
        after.removeValue(forKey: "plugins")
        #expect(after == before)
    }

    @Test func aNameAbsentFromTheSharedSetupCreatesNothing() throws {
        let home = try TempHome()
        try home.write("x", to: ".claude/skills/keep.md")
        let sharing = ProfileSharing(root: home.root)
        let profile = try sharing.createHome(accountId: "a")

        let outcomes = try sharing.share(accountId: "a", shareHistory: true)

        #expect(outcomes.first { $0.name == "skills" }?.outcome == .linked)
        #expect(outcomes.filter { $0.name != "skills" }.allSatisfy { $0.outcome == .sourceMissing })
        #expect(Set(treeSnapshot(profile).keys) == ["skills"])
        #expect(Set(treeSnapshot(home.root.claudeDefaultDir).keys) == ["skills", "skills/keep.md"])
    }

    @Test func noClaudeFolderAtAllCreatesNothing() throws {
        let home = try TempHome()
        let sharing = ProfileSharing(root: home.root)
        _ = try sharing.createHome(accountId: "a")

        let outcomes = try sharing.share(accountId: "a", shareHistory: true)

        #expect(outcomes.allSatisfy { $0.outcome == .sourceMissing })
        #expect(!FileManager.default.fileExists(atPath: home.root.claudeDefaultDir.path))
    }

    @Test func theSharedSetupIsIdenticalBeforeAndAfter() throws {
        let home = try homeWithSharedSetup()
        let sharing = ProfileSharing(root: home.root)
        _ = try sharing.createHome(accountId: "a")
        let before = treeSnapshot(home.root.claudeDefaultDir)

        _ = try sharing.share(accountId: "a", shareHistory: true)
        _ = try sharing.share(accountId: "a", shareHistory: true)

        #expect(treeSnapshot(home.root.claudeDefaultDir) == before)
    }

    @Test func sharingAnInvalidOrMissingProfileIsRefused() throws {
        let home = try homeWithSharedSetup()
        let sharing = ProfileSharing(root: home.root)

        #expect(throws: ProfileError.invalidAccountId) {
            _ = try sharing.share(accountId: "../x", shareHistory: false)
        }
        #expect(throws: ProfileError.notAFolder) {
            _ = try sharing.share(accountId: "never-created", shareHistory: false)
        }
    }
}
