import AppKit
import HomeyKit
import OSLog
import SwiftUI
import WebKit

/// Journal de la navigation entre dashboards (diagnostic).
let navigationLog = Logger(subsystem: "app.lucarne.mac", category: "navigation")

/// Titre de l'en-tête : le nom du dashboard, et un menu pour en choisir un autre s'il y en a plusieurs.
struct DashboardMenu: View {
    @Environment(AppModel.self) private var model
    var onSelect: (Int) -> Void

    var body: some View {
        let list = model.visibleDashboards
        let title = model.currentDashboard?.name ?? "Lucarne"
        if list.count > 1 {
            Menu {
                ForEach(Array(list.enumerated()), id: \.element.id) { index, dashboard in
                    Button {
                        navigationLog.notice("Menu du titre → dashboard n°\(index + 1)")
                        onSelect(index)
                    } label: {
                        if dashboard.id == model.currentDashboard?.id {
                            Label(dashboard.name, systemImage: "checkmark")
                        } else {
                            Text(dashboard.name)
                        }
                    }
                    .keyboardShortcut(index < 9 ? KeyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command) : nil)
                }
            } label: {
                // Un seul Text : avec Text + Image, le menu de macOS place l'image en tête, comme une icône.
                Text("\(title) ").font(.system(size: 13, weight: .semibold))
                    + Text(Image(systemName: "chevron.down")).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Changer de dashboard (⌘1…⌘9, ← →, ou balayage à deux doigts)")
        } else {
            Text(title).font(.system(size: 13, weight: .semibold))
        }
    }
}

/// Points de pagination sous l'en-tête, avec flèches ; affiché seulement s'il y a plusieurs dashboards.
struct DashboardPager: View {
    @Environment(AppModel.self) private var model
    var onSelect: (Int) -> Void
    var onStep: (Int) -> Void

    var body: some View {
        let list = model.visibleDashboards
        if list.count > 1 {
            HStack(spacing: 10) {
                arrow("chevron.left", offset: -1)
                HStack(spacing: 6) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, dashboard in
                        let active = dashboard.id == model.currentDashboard?.id
                        Button {
                            navigationLog.notice("Point → dashboard n°\(index + 1)")
                            onSelect(index)
                        } label: {
                            Circle()
                                .fill(active ? Color.primary.opacity(0.75) : Color.primary.opacity(0.2))
                                .frame(width: 6, height: 6)
                                .padding(3)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(dashboard.name)
                    }
                }
                arrow("chevron.right", offset: 1)
            }
            .padding(.bottom, 6)
        }
    }

    private func arrow(_ symbol: String, offset: Int) -> some View {
        let enabled = model.canShowDashboard(offset: offset)
        return Button {
            navigationLog.notice("Flèche \(offset > 0 ? "›" : "‹", privacy: .public)")
            onStep(offset)
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(enabled ? .secondary : .quaternary)
                .frame(width: 16, height: 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// Raccourcis du panneau, captés au niveau de sa fenêtre :
/// ← → pour changer de dashboard, et balayage horizontal à deux doigts sur le trackpad.
/// Rien n'est intercepté quand un champ de texte ou un widget d'app a le focus clavier.
struct PanelEventMonitor: NSViewRepresentable {
    /// Plusieurs dashboards : sinon on laisse passer tous les événements.
    var enabled: Bool
    var onStep: @MainActor (Int) -> Void
    var onSelect: @MainActor (Int) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.view = view
        context.coordinator.install()
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.enabled = enabled
        context.coordinator.onStep = onStep
        context.coordinator.onSelect = onSelect
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    func makeCoordinator() -> Coordinator { Coordinator(enabled: enabled, onStep: onStep, onSelect: onSelect) }

    @MainActor
    final class Coordinator {
        var enabled: Bool
        var onStep: @MainActor (Int) -> Void
        var onSelect: @MainActor (Int) -> Void
        weak var view: NSView?
        private var monitor: Any?
        private var swipeX: CGFloat = 0
        private var swipeY: CGFloat = 0
        private var swipeFired = false

        init(enabled: Bool, onStep: @escaping @MainActor (Int) -> Void, onSelect: @escaping @MainActor (Int) -> Void) {
            self.enabled = enabled
            self.onStep = onStep
            self.onSelect = onSelect
        }

        func install() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { [weak self] event in
                guard let self else { return event }
                // NSEvent n'est pas Sendable : on ne fait sortir du MainActor qu'un booléen.
                let consumed = MainActor.assumeIsolated { self.handle(event) == nil }
                return consumed ? nil : event
            }
        }

        func uninstall() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) -> NSEvent? {
            guard enabled, let window = view?.window, event.window === window else { return event }
            switch event.type {
            case .keyDown:
                let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
                // ⌘1…⌘9 : dashboard n°1 à 9.
                if modifiers == .command, let digit = event.charactersIgnoringModifiers.flatMap(Int.init), (1...9).contains(digit) {
                    navigationLog.notice("⌘\(digit)")
                    onSelect(digit - 1)
                    return nil
                }
                guard modifiers.isEmpty, !Self.isEditing(window.firstResponder) else { return event }
                switch event.keyCode {
                case 123: navigationLog.notice("Touche ←"); onStep(-1); return nil
                case 124: navigationLog.notice("Touche →"); onStep(1); return nil
                default: return event
                }
            case .scrollWheel:
                return handleScroll(event)
            default:
                return event
            }
        }

        /// Balayage : on cumule les déplacements d'un même geste ; s'il est nettement horizontal, on change de page.
        private func handleScroll(_ event: NSEvent) -> NSEvent? {
            // Molette classique (sans phase) : on laisse défiler.
            if event.phase.isEmpty && event.momentumPhase.isEmpty { return event }
            if event.phase.contains(.began) {
                swipeX = 0
                swipeY = 0
                swipeFired = false
            }
            if !event.momentumPhase.isEmpty {
                return swipeFired ? nil : event // l'inertie d'un balayage déjà traité est ignorée
            }
            swipeX += event.scrollingDeltaX
            swipeY += event.scrollingDeltaY
            if !swipeFired, abs(swipeX) > 60, abs(swipeX) > 2 * abs(swipeY) {
                swipeFired = true
                navigationLog.notice("Balayage \(self.swipeX > 0 ? "vers la droite" : "vers la gauche", privacy: .public)")
                // Doigts vers la droite (défilement naturel : deltaX > 0) : dashboard précédent.
                onStep(swipeX > 0 ? -1 : 1)
            }
            return swipeFired || abs(swipeX) > 2 * abs(swipeY) + 4 ? nil : event
        }

        private static func isEditing(_ responder: NSResponder?) -> Bool {
            var current = responder
            while let view = current as? NSView {
                if view is NSText || view is NSTextView || view is WKWebView { return true }
                current = view.superview
            }
            return responder is NSText
        }
    }
}

// MARK: - Fenêtre ancrée par le haut

/// Garde le haut de la fenêtre du panneau sous la barre des menus quand sa hauteur change.
/// AppKit redimensionne en gardant le bord bas : en rétrécissant, le panneau descendait ; en grandissant,
/// la fenêtre butait contre le haut de l'écran et le contenu était coupé (en-tête invisible).
/// On impose donc nous-mêmes le cadre : le haut fixe, la hauteur idéale du contenu SwiftUI.
struct WindowTopAnchor: NSViewRepresentable {
    /// Change à chaque changement de contenu (dashboard affiché…) : déclenche un réajustement.
    var token: String

    func makeNSView(context: Context) -> AnchorView { AnchorView() }
    func updateNSView(_ view: AnchorView, context: Context) {
        guard view.token != token else { return }
        view.token = token
        view.scheduleFit()
    }

    final class AnchorView: NSView {
        var token = ""
        private var observers: [NSObjectProtocol] = []
        private var top: CGFloat?
        private var fitting = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { top = nil; return }
            top = window.frame.maxY
            let center = NotificationCenter.default
            // Un déplacement venu d'ailleurs (ouverture sous l'icône, glisser) fixe la nouvelle position du haut.
            observers.append(center.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.fitting else { return }
                    self.top = self.window?.frame.maxY
                }
            })
            observers.append(center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.fit() }
            })
        }

        /// Après la mise en page du nouveau contenu, puis après l'animation de glissement.
        func scheduleFit() {
            for delay in [0.0, 0.05, 0.3] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.fit() }
            }
        }

        /// Placée en arrière-plan du panneau, cette vue a exactement sa taille : un changement de taille du
        /// contenu passe par ici.
        override func setFrameSize(_ newSize: NSSize) {
            let changed = abs(newSize.height - frame.height) > 0.5
            super.setFrameSize(newSize)
            guard changed else { return }
            // Tout de suite, dans la même passe d'affichage : sinon, en agrandissant, la fenêtre de
            // MenuBarExtra grandit d'abord à sa façon (depuis le bas) avant notre correction.
            fit()
            scheduleFit()
        }

        private func fit() {
            // Hauteur du panneau SwiftUI (fixe : tous ses éléments ont leur hauteur idéale), pas celle de la
            // fenêtre : la vue d'hébergement de MenuBarExtra ne donne pas de taille idéale exploitable.
            let panelHeight = bounds.height.rounded()
            guard !fitting, let window, panelHeight > 1 else { return }
            let top = self.top ?? window.frame.maxY
            let width = window.contentRect(forFrameRect: window.frame).width
            var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: width, height: panelHeight))
            frame.origin.x = window.frame.minX
            if let screen = window.screen ?? NSScreen.main {
                frame.size.height = min(frame.height, top - screen.visibleFrame.minY)
            }
            frame.origin.y = top - frame.height
            guard abs(frame.minY - window.frame.minY) > 0.5 || abs(frame.height - window.frame.height) > 0.5 else { return }
            navigationLog.notice("Panneau : \(Int(window.frame.height)) → \(Int(frame.height)) pt, haut fixe à \(Int(top))")
            fitting = true
            window.setFrame(frame, display: true)
            fitting = false
        }
    }
}
