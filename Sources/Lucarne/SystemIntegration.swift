import AppKit
import OSLog
import ServiceManagement

private let systemLog = Logger(subsystem: "app.lucarne.mac", category: "systeme")

// MARK: - Ouverture à l'ouverture de session

/// Lancement de Lucarne à l'ouverture de session (Réglages Système › Général › Ouverture).
@MainActor
enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// macOS peut demander une validation dans les Réglages Système : on le signale plutôt que d'échouer en silence.
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
        systemLog.notice("Ouverture à l'ouverture de session : \(enabled ? "activée" : "désactivée", privacy: .public)")
    }
}
