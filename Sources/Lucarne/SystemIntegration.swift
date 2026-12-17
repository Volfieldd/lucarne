import AppKit
import Carbon.HIToolbox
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

// MARK: - Raccourci global

/// Raccourci clavier global (Contrôle + Option + H) qui ouvre ou ferme le panneau, depuis n'importe quelle app.
/// RegisterEventHotKey (Carbon) ne demande aucune autorisation d'accessibilité.
@MainActor
final class GlobalHotKey {
    static let shared = GlobalHotKey()
    static let label = "Contrôle + Option + H"

    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    func setEnabled(_ enabled: Bool) {
        enabled ? register() : unregister()
    }

    private func register() {
        guard hotKey == nil else { return }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                systemLog.info("Raccourci pressé")
                Task { @MainActor in PanelToggle.toggle() }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        let id = EventHotKeyID(signature: OSType(0x4C55_434E), id: 1) // « LUCN »
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_H), UInt32(controlKey | optionKey), id,
                                         GetApplicationEventTarget(), 0, &hotKey)
        if status == noErr {
            systemLog.info("Raccourci \(Self.label, privacy: .public) enregistré")
        } else {
            hotKey = nil
            systemLog.error("Raccourci \(Self.label, privacy: .public) indisponible (déjà pris ?) : \(status)")
        }
    }

    private func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
    }
}

/// Ouvre ou ferme le panneau de la barre des menus, comme un clic sur l'icône.
/// MenuBarExtra n'a pas d'API pour cela : on clique le bouton de l'élément de barre des menus.
@MainActor
enum PanelToggle {
    static func toggle() {
        CameraSession.panelWillOpen(trigger: "raccourci")
        for window in NSApp.windows where String(describing: type(of: window)).contains("NSStatusBarWindow") {
            if let button = findButton(in: window.contentView) {
                button.performClick(nil)
                return
            }
        }
        systemLog.error("Bouton de la barre des menus introuvable")
    }

    private static func findButton(in view: NSView?) -> NSButton? {
        guard let view else { return nil }
        if let button = view as? NSButton { return button }
        for subview in view.subviews {
            if let button = findButton(in: subview) { return button }
        }
        return nil
    }
}
