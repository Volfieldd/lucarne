import HomeyKit
import SwiftUI

/// Panneau ouvert depuis la barre de menus.
struct PanelView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            header
            if model.phase == .ready {
                DashboardPager(onSelect: select, onStep: step)
            }
            content
                .frame(maxWidth: .infinity)
            if let error = model.actionError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }
        }
        .frame(width: 380)
        .background(WindowTopAnchor(token: "\(model.phase)|\(model.currentDashboard?.id ?? "")"))
        .background(PanelEventMonitor(enabled: model.phase == .ready && model.visibleDashboards.count > 1, onStep: step, onSelect: select))
        .onChange(of: model.currentDashboard?.id) { columnIndex = 0 }
    }

    // MARK: Navigation entre dashboards

    private func step(_ offset: Int) {
        guard model.canShowDashboard(offset: offset) else { return }
        model.showDashboard(offset: offset)
        slideIn(forward: offset > 0)
    }

    private func select(_ index: Int) {
        let list = model.visibleDashboards
        guard list.indices.contains(index) else { return }
        let currentIndex = list.firstIndex { $0.id == model.currentDashboard?.id } ?? 0
        guard index != currentIndex else { return }
        model.selectedDashboardID = list[index].id
        slideIn(forward: index > currentIndex)
    }

    /// Décalage et opacité du contenu, pour l'arrivée d'un dashboard.
    @State private var slideOffset: CGFloat = 0
    @State private var slideOpacity: Double = 1

    /// Le nouveau dashboard s'affiche tout de suite, à sa taille (la fenêtre n'est redimensionnée qu'une fois),
    /// puis glisse en place. Seuls le décalage et l'opacité sont animés : ils ne touchent pas à la mise en page,
    /// donc ni à la taille de la fenêtre ni aux widgets web. Animer le changement lui-même redimensionnait la
    /// fenêtre à chaque image.
    private func slideIn(forward: Bool) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            slideOffset = forward ? 28 : -28
            slideOpacity = 0
        }
        DispatchQueue.main.async {
            withAnimation(.easeOut(duration: 0.2)) {
                slideOffset = 0
                slideOpacity = 1
            }
        }
    }

    // MARK: En-tête

    private var header: some View {
        HStack(spacing: 8) {
            DashboardMenu(onSelect: select)
            if let user = model.snapshot.user, user.present != nil {
                Image(systemName: user.present == true ? "person.fill.checkmark" : "person.fill.xmark")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .help(user.present == true ? "Présent" : "Absent")
            }
            Spacer()
            BatteryBadge()
            if model.isRefreshing {
                ProgressView().controlSize(.mini)
            }
            PanelMenu()
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    // MARK: Contenu

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .needsSetup:
            ConnectionForm()
                .padding(16)
        case .loading:
            ProgressView("Connexion à Homey…")
                .padding(40)
        case .failed(let message):
            VStack(spacing: 12) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(message)
                    .multilineTextAlignment(.center)
                    .font(.callout)
                Button("Réessayer") { Task { await model.refresh() } }
            }
            .padding(24)
        case .ready:
            ScrollView {
                tiles
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                    .id(model.currentDashboard?.id)
                    .offset(x: slideOffset)
                    .opacity(slideOpacity)
            }
            .clipped()
            .frame(maxHeight: 680)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @State private var columnIndex = 0

    /// Développement : LUCARNE_PREVIEW_ONLY=thermostat,app_webview n'affiche que ces types de widgets.
    private static let previewFilter: (DashboardWidget) -> Bool = {
        guard let only = ProcessInfo.processInfo.environment["LUCARNE_PREVIEW_ONLY"] else { return { _ in true } }
        let kinds = Set(only.split(separator: ",").map(String.init))
        return { kinds.contains($0.type) }
    }()

    @ViewBuilder
    private var tiles: some View {
        // Avec LUCARNE_PREVIEW_ONLY, les colonnes sans widget retenu disparaissent aussi.
        let columns = model.currentDashboard?.columns.filter { !$0.widgets.filter(Self.previewFilter).isEmpty } ?? []
        if !columns.isEmpty {
            let index = min(columnIndex, max(columns.count - 1, 0))
            VStack(spacing: 8) {
                // Comme sur le mobile, un dashboard peut avoir plusieurs colonnes : une page par colonne.
                if columns.count > 1 {
                    Picker("Colonne", selection: $columnIndex) {
                        ForEach(columns.indices, id: \.self) { Text("\($0 + 1)").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                ForEach(WidgetRow.rows(columns[index].widgets.filter(Self.previewFilter))) { row in
                    switch row {
                    case .single(let widget):
                        WidgetCard(widget: widget)
                    case .pair(let left, let right):
                        HStack(alignment: .top, spacing: 8) {
                            WidgetCard(widget: left)
                            WidgetCard(widget: right)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        } else if !model.snapshot.favoriteDevices.isEmpty {
            FavoritesCard(devices: model.snapshot.favoriteDevices)
        } else {
            Text("Aucun dashboard ni favori sur cette Homey.\nCrée un dashboard dans l'app mobile Homey.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(24)
        }
    }

}

/// Menu de l'engrenage : actualiser, Homey web, réglages, quitter.
struct PanelMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Menu {
            if let date = model.lastRefresh {
                Text("Mis à jour à \(date.formatted(date: .omitted, time: .shortened))")
            }
            Button("Actualiser") { Task { await model.refresh() } }
                .disabled(model.phase == .needsSetup)
            Button("Ouvrir Homey dans le navigateur") { model.openHomeyWebApp() }
            Divider()
            Button("Réglages…") {
                NSApp.activate()
                openSettings()
            }
            Button("Quitter Lucarne") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Menu")
    }
}
