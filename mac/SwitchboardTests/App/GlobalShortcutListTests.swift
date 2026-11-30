import Testing
@testable import SwitchboardShared

// Contract A7.1: the global shortcuts and their initial keys.
@Suite struct GlobalShortcutListTests {
    @Test func theListIsPopoverPanelThenAccountsOneToNineOnControlOptionCommand() {
        let list = GlobalShortcut.all

        #expect(list.map(\.title) == ["Open Switchboard", "Open Sessions panel"]
            + (1...9).map { "Switch Code to account \($0)" })
        #expect(list.map(\.initialKey) == ["c", "s"] + (1...9).map(String.init))
        #expect(list.map(\.action) == [.openPopover, .openSessionsPanel] + (1...9).map { .switchCode(position: $0) })
        #expect(list.map(\.name) == ["openPopover", "openSessionsPanel"] + (1...9).map { "switchCode\($0)" })
    }

    @Test func storageNamesAreUniqueAndHoldNoDot() {
        let names = GlobalShortcut.all.map(\.name)

        #expect(Set(names).count == names.count)
        #expect(names.allSatisfy { !$0.isEmpty && !$0.contains(".") })
    }
}
