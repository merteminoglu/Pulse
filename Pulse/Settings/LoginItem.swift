import AppKit
import ServiceManagement

@MainActor
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled { try service.register() } else { try service.unregister() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't change Open at login"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
        // macOS may hold the request until it's allowed in Login Items settings.
        if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}
