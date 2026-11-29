import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct PointerEdgeTests {
    @Test func anUnreadablePointerIsInvalidNotSystemDefault() throws {
        let home = try TempHome()
        try FileManager.default.createDirectory(at: home.root.pointerFile, withIntermediateDirectories: true)
        #expect(Pointer(root: home.root).read() == .invalid)
    }

    @Test func aFolderURLIsWrittenWithoutATrailingSlash() throws {
        let home = try TempHome()
        let profile = home.url.appendingPathComponent("profiles/acc-1/home", isDirectory: true)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)

        try Pointer(root: home.root).write(configDir: profile)

        let stored = try String(contentsOf: home.root.pointerFile, encoding: .utf8)
        #expect(stored == home.url.path + "/profiles/acc-1/home")
    }

    @Test func dotSegmentsAreNormalisedAway() throws {
        let home = try TempHome()
        try Pointer(root: home.root).write(configDir: URL(fileURLWithPath: "/tmp/a/../b"))
        #expect(try String(contentsOf: home.root.pointerFile, encoding: .utf8) == "/tmp/b")
    }

    @Test(arguments: ["/p\r\n", "/a\r\n/b", "/a\r/b"])
    func carriageReturnsMakeThePointerInvalid(content: String) throws {
        let home = try TempHome()
        try home.write(content, to: ".switchboard/active-claude-config-dir")
        #expect(Pointer(root: home.root).read() == .invalid)
    }

    @Test func aWriteThatCannotCreateTheFolderThrowsAPointerError() throws {
        let home = try TempHome()
        try home.write("not a folder", to: ".switchboard")
        #expect(throws: PointerError.ioFailure) {
            try Pointer(root: home.root).write(configDir: URL(fileURLWithPath: "/tmp/p"))
        }
    }
}
