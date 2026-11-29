import Foundation
import Testing
@testable import SwitchboardShared

private func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

@Suite struct SafeFSAtomicTests {
    @Test func aKillAtAnyStepBeforeTheRenameLeavesTheOldFileIntact() throws {
        let home = try TempHome()
        let target = try home.write("old content\n", to: ".zshrc")
        let seen = LockedBox<[(AtomicWriteStep, String)]>([])

        try SafeFS.atomicWrite(Data("new content\n".utf8), to: target) { step in
            // What is on disk at this moment is what a kill now would leave behind.
            let onDisk = (try? read(target)) ?? "<missing>"
            seen.mutate { $0.append((step, onDisk)) }
        }

        let steps = seen.value
        #expect(steps.map(\.0) == [.tempWritten, .tempSynced, .renamed, .directorySynced])
        for (step, onDisk) in steps {
            let expected = (step == .tempWritten || step == .tempSynced) ? "old content\n" : "new content\n"
            #expect(onDisk == expected, "\(step)")
        }
        #expect(try read(target) == "new content\n")
    }

    @Test func theTempFileIsCompleteBeforeTheRename() throws {
        let home = try TempHome()
        let target = try home.write("old", to: "file.txt")
        let payload = String(repeating: "x", count: 200_000)
        let tempContents = LockedBox<[String]>([])

        try SafeFS.atomicWrite(Data(payload.utf8), to: target) { step in
            guard step == .tempSynced else { return }
            let temps = (try? FileManager.default.contentsOfDirectory(atPath: home.url.path)) ?? []
            for name in temps where name.hasPrefix(SafeFS.tempPrefix(for: target)) {
                tempContents.mutate { $0.append((try? read(home.url.appendingPathComponent(name))) ?? "") }
            }
        }
        #expect(tempContents.value == [payload])
    }

    @Test func leftoverTempFilesFromAKilledWriteAreRemovedByTheNextWrite() throws {
        let home = try TempHome()
        let target = try home.write("old", to: "file.txt")
        let leftover = try home.write("half", to: SafeFS.tempPrefix(for: target) + "dead")
        let unrelated = try home.write("keep", to: ".other.sbtmp-dead")

        try SafeFS.atomicWrite(Data("new".utf8), to: target)

        #expect(!FileManager.default.fileExists(atPath: leftover.path))
        #expect(FileManager.default.fileExists(atPath: unrelated.path))
        let names = try FileManager.default.contentsOfDirectory(atPath: home.url.path)
        #expect(!names.contains { $0.hasPrefix(SafeFS.tempPrefix(for: target)) })
    }

    @Test func aRewrittenFileKeepsItsPermissions() throws {
        let home = try TempHome()
        let target = try home.write("old", to: "settings.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)

        try SafeFS.atomicWrite(Data("new".utf8), to: target)

        let mode = try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func aSymlinkedFileIsWrittenAtItsTargetAndTheLinkStays() throws {
        let home = try TempHome()
        let real = try home.write("old", to: "dotfiles/zshrc")
        let link = home.url.appendingPathComponent(".zshrc")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        try SafeFS.atomicWrite(Data("new".utf8), to: link)

        let attributes = try FileManager.default.attributesOfItem(atPath: link.path)
        #expect(attributes[.type] as? FileAttributeType == .typeSymbolicLink)
        #expect(try read(real) == "new")
    }

    @Test func aMissingFileAndFolderAreCreated() throws {
        let home = try TempHome()
        let target = home.url.appendingPathComponent("a/b/new.txt")
        try SafeFS.atomicWrite(Data("hello".utf8), to: target)
        #expect(try read(target) == "hello")
    }
}
