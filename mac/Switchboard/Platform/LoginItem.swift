import ServiceManagement
import SwitchboardShared

/// *Launch at login* through `SMAppService`; called only from the Settings toggle.
struct LoginItem: LoginItemControlling {
    func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
