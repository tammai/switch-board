import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct PointerTests {
    @Test func aWrittenProfilePathReadsBackAsThatProfile() throws {
        let home = try TempHome()
        let pointer = Pointer(root: home.root)
        let profile = URL(fileURLWithPath: "/Users/someone/Library/Application Support/Switchboard/profiles/a/home")

        try pointer.write(configDir: profile)

        let file = home.url.appendingPathComponent(".switchboard/active-claude-config-dir")
        #expect(try String(contentsOf: file, encoding: .utf8) == profile.path)
        #expect(pointer.read() == .profile(profile))
    }

    @Test func systemDefaultIsWrittenAsAnEmptyFile() throws {
        let home = try TempHome()
        let pointer = Pointer(root: home.root)
        try pointer.write(configDir: URL(fileURLWithPath: "/tmp/p"))
        try pointer.write(configDir: nil)
        #expect(try Data(contentsOf: home.root.pointerFile).isEmpty)
        #expect(pointer.read() == .systemDefault)
    }

    @Test func aMissingPointerIsSystemDefault() throws {
        #expect(Pointer(root: try TempHome().root).read() == .systemDefault)
    }

    @Test(arguments: ["\n", "  \n"])
    func whitespaceOnlyIsSystemDefault(content: String) throws {
        let home = try TempHome()
        try home.write(content, to: ".switchboard/active-claude-config-dir")
        #expect(Pointer(root: home.root).read() == .systemDefault)
    }

    @Test func aTrailingNewlineWrittenByHandIsTolerated() throws {
        let home = try TempHome()
        try home.write("/tmp/profile\n", to: ".switchboard/active-claude-config-dir")
        #expect(Pointer(root: home.root).read() == .profile(URL(fileURLWithPath: "/tmp/profile")))
    }

    @Test(arguments: ["relative/path", "~/profile", "/a\n/b", "garbage \u{0}"])
    func contentThatIsNotOneAbsolutePathIsInvalid(content: String) throws {
        let home = try TempHome()
        try home.write(content, to: ".switchboard/active-claude-config-dir")
        #expect(Pointer(root: home.root).read() == .invalid)
    }

    @Test func aPathWithANewlineIsRefused() throws {
        let home = try TempHome()
        let pointer = Pointer(root: home.root)
        try pointer.write(configDir: URL(fileURLWithPath: "/tmp/good"))
        #expect(throws: PointerError.invalidPath) {
            try pointer.write(configDir: URL(fileURLWithPath: "/tmp/bad\npath"))
        }
        #expect(pointer.read() == .profile(URL(fileURLWithPath: "/tmp/good")))
    }

    @Test func thePointerFolderIsPrivate() throws {
        let home = try TempHome()
        try Pointer(root: home.root).write(configDir: nil)
        let mode = try FileManager.default.attributesOfItem(atPath: home.root.switchboardDir.path)[.posixPermissions]
        #expect(mode as? Int == 0o700)
    }
}
