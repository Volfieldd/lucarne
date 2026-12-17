import AppKit
import SwiftUI

@main
struct LucarneApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            PanelView()
                .environment(model)
        } label: {
            MenuBarLabel()
                .environment(model)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var previewWindow: NSWindow?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Pas d'icône dans le Dock, même lancé hors bundle (swift run). Le .app le fait aussi via LSUIElement.
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { PanelOpenSignal.install() }
        // Développement : LUCARNE_PREVIEW=1 ouvre aussi le panneau dans une fenêtre ordinaire (captures, tests).
        guard ProcessInfo.processInfo.environment["LUCARNE_PREVIEW"] == "1" else { return }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 760),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Lucarne — aperçu"
        window.contentView = NSHostingView(rootView: PanelView().environment(AppModel.shared))
        window.center()
        window.makeKeyAndOrderFront(nil)
        // Au premier plan : une fenêtre masquée ne lance pas les caméras (voir CameraHostView).
        NSApp.activate()
        // LUCARNE_PREVIEW_FLOAT=1 : l'aperçu reste au-dessus des autres apps (mesures des caméras).
        if ProcessInfo.processInfo.environment["LUCARNE_PREVIEW_FLOAT"] == "1" { window.level = .floating }
        previewWindow = window
    }
}

/// Icône de la barre de menus, avec la puissance instantanée en option.
struct MenuBarLabel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let power = model.menuBarPowerText {
            HStack(spacing: 4) {
                Image(systemName: "house.fill")
                Text(power)
            }
        } else {
            Image(systemName: model.phase == .ready ? "house.fill" : "house")
        }
    }
}
