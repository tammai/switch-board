import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct ProfileIdentityTests {
    private func profile(with json: String?) throws -> (TempHome, URL) {
        let home = try TempHome()
        let dir = home.url.appendingPathComponent("profile", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let json { try Data(json.utf8).write(to: dir.appendingPathComponent(".claude.json")) }
        return (home, dir)
    }

    @Test func theIdentityIsReadFromOauthAccount() throws {
        let (home, dir) = try profile(with: """
            {"numStartups": 3, "oauthAccount": {"accountUuid": "11111111-aaaa-4aaa-8aaa-111111111111",
             "emailAddress": "someone@example.com", "organizationUuid": "22222222-bbbb-4bbb-8bbb-222222222222",
             "organizationName": "Example Org", "displayName": "Someone"}}
            """)
        _ = home

        #expect(ProfileIdentityReader.read(configDir: dir) == .signedIn(ProfileIdentity(
            accountUuid: "11111111-aaaa-4aaa-8aaa-111111111111", email: "someone@example.com",
            orgUuid: "22222222-bbbb-4bbb-8bbb-222222222222", orgName: "Example Org")))
    }

    @Test func optionalKeysMayBeMissingOrNull() throws {
        let (home, dir) = try profile(with: #"{"oauthAccount": {"accountUuid": "u1", "organizationUuid": null}}"#)
        _ = home

        #expect(ProfileIdentityReader.read(configDir: dir) == .signedIn(ProfileIdentity(
            accountUuid: "u1", email: nil, orgUuid: nil, orgName: nil)))
    }

    @Test(arguments: [nil, "{}", #"{"oauthAccount": null}"#, #"{"other": 1}"#])
    func noFileOrNoOauthAccountIsNotSignedIn(json: String?) throws {
        let (home, dir) = try profile(with: json)
        _ = home
        #expect(ProfileIdentityReader.read(configDir: dir) == .notSignedIn)
    }

    @Test(arguments: [
        "not json",
        "[]",
        "\"text\"",
        #"{"oauthAccount": "u1"}"#,
        #"{"oauthAccount": {}}"#,
        #"{"oauthAccount": {"accountUuid": ""}}"#,
        #"{"oauthAccount": {"accountUuid": 42}}"#,
        #"{"oauthAccount": {"accountUuid": "u1", "emailAddress": 7}}"#,
        #"{"oauthAccount": {"accountUuid": "u1", "organizationUuid": ["x"]}}"#,
        #"{"oauthAccount": {"accountUuid": "u1", "organizationName": {"a": 1}}}"#
    ])
    func anUnexpectedShapeIsUnknown(json: String) throws {
        let (home, dir) = try profile(with: json)
        _ = home
        #expect(ProfileIdentityReader.read(configDir: dir) == .unknown)
    }

    @Test func anUnreadableFileIsUnknown() throws {
        let (home, dir) = try profile(with: nil)
        _ = home
        // A folder where the file should be can't be read as a file.
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".claude.json"),
                                                withIntermediateDirectories: false)
        #expect(ProfileIdentityReader.read(configDir: dir) == .unknown)
    }
}
