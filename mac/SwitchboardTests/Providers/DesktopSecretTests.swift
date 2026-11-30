import Foundation
import Testing
@testable import SwitchboardShared

@Suite struct DesktopSecretTests {
    typealias Kit = DesktopHarness

    /// Every 12-character piece of a token-like string in the fake login files.
    static let secretPieces: [String] = {
        let secrets = (Array(Kit.loginA.values) + Array(Kit.loginB.values)).flatMap { text in
            text.split(whereSeparator: { " \",:{}".contains($0) }).map(String.init)
                .filter { $0.hasPrefix("sk-ant-") || $0.hasPrefix("eyJ") }
        }
        return secrets.flatMap { secret in
            stride(from: 0, to: max(secret.count - 12, 1), by: 4).map { start in
                let begin = secret.index(secret.startIndex, offsetBy: start)
                return String(secret[begin..<(secret.index(begin, offsetBy: 12, limitedBy: secret.endIndex)
                    ?? secret.endIndex)])
            }
        }
    }()

    func expectNoSecret(in text: String, _ place: String) {
        for piece in Self.secretPieces { #expect(!text.contains(piece), "\(place) holds \(piece)") }
    }

    @Test func noLoginBytesReachLogsTheStoreOrErrorsAcrossEveryOperation() async throws {
        #expect(!Self.secretPieces.isEmpty)
        let harness = try Kit()
        try await harness.standardSetup()
        try await harness.provider.switchTo(accountId: Kit.idB, confirmed: false, origin: .switchboard)
        try await harness.provider.saveCurrentLogin(as: Kit.idB, confirmed: false)

        let cookies = harness.dataDir.appendingPathComponent("Cookies")
        await harness.provider.setOnStep { step in
            if step == .itemCopied("Cookies") { try Data("corrupted".utf8).write(to: cookies) }
        }
        var errors: [String] = []
        do {
            try await harness.provider.switchTo(accountId: Kit.idA, confirmed: false, origin: .switchboard)
        } catch {
            errors.append(String(describing: error))
        }
        await harness.provider.setOnStep(nil)

        // A journal left behind, recovered by a second run over the same home.
        let captured = LockedBox<TempHome?>(nil)
        let home = harness.home
        await harness.provider.setOnStep { step in
            guard step == .outgoingSaved, captured.value == nil else { return }
            let copy = try TempHome()
            try FileManager.default.removeItem(at: copy.url)
            try FileManager.default.copyItem(at: home.url, to: copy.url)
            captured.mutate { $0 = copy }
        }
        try await harness.provider.switchTo(accountId: Kit.idA, confirmed: false, origin: .switchboard)
        let second = try Kit(home: try #require(captured.value))
        #expect(await second.provider.recoverInterruptedOperation() == .restored)

        for line in harness.logs.lines + second.logs.lines { expectNoSecret(in: line, "log") }
        for error in errors { expectNoSecret(in: error, "error") }
        for event in try await harness.desktopEvents() + second.desktopEvents() {
            expectNoSecret(in: event.error ?? "", "switch_event.error")
        }
        for vaultHome in [harness.home, second.home] {
            let folder = vaultHome.root.appSupportDir
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path)
            where name.hasPrefix("switchboard.db") {
                let bytes = try Data(contentsOf: folder.appendingPathComponent(name))
                expectNoSecret(in: String(bytes: bytes, encoding: .isoLatin1) ?? "", name)
            }
        }
    }
}
