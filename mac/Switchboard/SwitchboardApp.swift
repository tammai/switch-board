import SwiftUI
import SwitchboardShared

@main
struct SwitchboardApp: App {
    var body: some Scene {
        MenuBarExtra(SwitchboardInfo.name, systemImage: "person.2.circle") {
            Text(SwitchboardInfo.name)
                .padding()
        }
        .menuBarExtraStyle(.window)
    }
}
