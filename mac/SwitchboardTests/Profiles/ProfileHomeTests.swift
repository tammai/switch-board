import Foundation
import Testing
@testable import SwitchboardShared

func posixMode(_ url: URL) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    return (attributes[.posixPermissions] as? NSNumber)?.intValue ?? -1
}

/// Every path under `url`, with link targets and file bytes, to prove a tree is unchanged.
func treeSnapshot(_ url: URL) -> [String: String] {
    var snapshot: [String: String] = [:]
    let manager = FileManager.default
    guard let enumerator = manager.enumerator(atPath: url.path) else { return snapshot }
    while let relative = enumerator.nextObject() as? String {
        let path = url.appendingPathComponent(relative).path
        if let target = try? manager.destinationOfSymbolicLink(atPath: path) {
            snapshot[relative] = "link:" + target
        } else if let data = manager.contents(atPath: path) {
            snapshot[relative] = "file:" + data.base64EncodedString()
        } else {
            snapshot[relative] = "dir"
        }
    }
    return snapshot
}

@Suite struct ProfileHomeTests {
    @Test func aManagedProfileHomeIsCreatedUnderAppSupportWithMode0700() throws {
        let home = try TempHome()
        let sharing = ProfileSharing(root: home.root)

        let created = try sharing.createHome(accountId: "acct-1")

        let expected = home.url.appendingPathComponent(
            "Library/Application Support/Switchboard/claude-profiles/acct-1/home", isDirectory: true)
        #expect(created.standardizedFileURL.path == expected.path)
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: expected.path, isDirectory: &isDirectory)
        #expect(exists && isDirectory.boolValue)
        #expect(try posixMode(expected) == 0o700)
        #expect(try posixMode(expected.deletingLastPathComponent()) == 0o700)
    }

    @Test func creatingAgainKeepsWhatIsThere() throws {
        let home = try TempHome()
        let sharing = ProfileSharing(root: home.root)
        let created = try sharing.createHome(accountId: "acct-1")
        let file = created.appendingPathComponent(".claude.json")
        try Data("{}".utf8).write(to: file)

        _ = try sharing.createHome(accountId: "acct-1")

        #expect(try Data(contentsOf: file) == Data("{}".utf8))
    }

    @Test(arguments: ["", ".", "..", "a/b", "../x", "system", "-lead", ".hidden", "a b", "a\nb",
                      String(repeating: "a", count: 129)])
    func anInvalidAccountIdIsRefusedAndNothingIsCreated(accountId: String) throws {
        let home = try TempHome()
        let sharing = ProfileSharing(root: home.root)

        #expect(throws: ProfileError.invalidAccountId) {
            _ = try sharing.createHome(accountId: accountId)
        }
        #expect(treeSnapshot(home.url).isEmpty)
    }

    @Test func aLongestValidIdIsAccepted() throws {
        let home = try TempHome()
        let id = String(repeating: "a", count: 128)
        _ = try ProfileSharing(root: home.root).createHome(accountId: id)
    }

    @Test func anExistingHomeThatIsAFileIsRefused() throws {
        let home = try TempHome()
        try home.write("x", to: "Library/Application Support/Switchboard/claude-profiles/acct-1/home")

        #expect(throws: ProfileError.notAFolder) {
            _ = try ProfileSharing(root: home.root).createHome(accountId: "acct-1")
        }
    }

    @Test func anExistingHomeThatIsASymlinkIsRefused() throws {
        let home = try TempHome()
        let elsewhere = home.url.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let parent = home.root.profilesDir.appendingPathComponent("acct-1", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: parent.appendingPathComponent("home"),
                                                   withDestinationURL: elsewhere)

        #expect(throws: ProfileError.notAFolder) {
            _ = try ProfileSharing(root: home.root).createHome(accountId: "acct-1")
        }
    }

    @Test func anAccountFolderThatIsASymlinkIsRefused() throws {
        let home = try TempHome()
        let elsewhere = home.url.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.root.profilesDir, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: home.root.profilesDir.appendingPathComponent("acct-1"),
                                                   withDestinationURL: elsewhere)

        #expect(throws: ProfileError.notAFolder) {
            _ = try ProfileSharing(root: home.root).createHome(accountId: "acct-1")
        }
        #expect(treeSnapshot(elsewhere).isEmpty)
    }
}
