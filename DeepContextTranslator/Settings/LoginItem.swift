import ServiceManagement

/// "Open at login", through macOS's login items (System Settings → General → Login Items).
/// macOS keeps the setting, so it isn't stored in UserDefaults.
@MainActor
enum LoginItem {
    enum State {
        case on
        case off
        /// Registered, but the user has to allow it in System Settings → General → Login Items.
        case needsApproval
    }

    static var state: State {
        switch SMAppService.mainApp.status {
        case .enabled: return .on
        case .requiresApproval: return .needsApproval
        default: return .off
        }
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
        Log.services.info("Open at login \(enabled ? "on" : "off", privacy: .public) (status now \(String(describing: SMAppService.mainApp.status), privacy: .public))")
    }

    static func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
