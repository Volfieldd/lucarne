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
        // LUCARNE_PREVIEW_SCROLL=<secondes> : l'aperçu défile d'un écran à chaque fois, puis revient en haut
        // (caméras qui entrent dans la zone visible et en sortent).
        if let seconds = ProcessInfo.processInfo.environment["LUCARNE_PREVIEW_SCROLL"].flatMap(Double.init) {
            Task { @MainActor [weak window] in
                while let window {
                    try? await Task.sleep(for: .seconds(seconds))
                    guard let scroll = Self.scrollView(in: window.contentView), let document = scroll.documentView else { continue }
                    let clip = scroll.contentView
                    let range = max(0, document.frame.height - clip.bounds.height)
                    // Position mesurée depuis le haut, quel que soit le sens des coordonnées du document.
                    let fromTop = document.isFlipped ? clip.bounds.minY : range - clip.bounds.minY
                    let next = fromTop >= range - 1 ? 0 : min(range, fromTop + clip.bounds.height * 0.6)
                    clip.scroll(to: NSPoint(x: 0, y: document.isFlipped ? next : range - next))
                    scroll.reflectScrolledClipView(clip)
                }
            }
        }
        previewWindow = window
    }
}

extension AppDelegate {
    /// Première zone de défilement verticale de la vue (aperçu de développement).
    static func scrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let scroll = view as? NSScrollView, scroll.hasVerticalScroller || (scroll.documentView?.frame.height ?? 0) > scroll.bounds.height { return scroll }
        for sub in view.subviews { if let found = scrollView(in: sub) { return found } }
        return nil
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
