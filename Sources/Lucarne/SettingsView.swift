import HomeyKit
import SwiftUI

/// Saisie de l'adresse et de la clé API, avec test de connexion avant enregistrement.
struct ConnectionForm: View {
    @Environment(AppModel.self) private var model
    @State private var urlText = Credentials.storedURLText
    @State private var token = ""
    @State private var isTesting = false
    @State private var error: String?
    @State private var discovered: [DiscoveredHomey] = []
    @State private var searchTimedOut = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Connexion à ta Homey")
                .font(.headline)
            discoverySection
            TextField("Adresse (ex. 192.168.1.42:4859)", text: $urlText)
                .textFieldStyle(.roundedBorder)
            SecureField("Clé API", text: $token)
                .textFieldStyle(.roundedBorder)
            Text("Crée une clé dans la web app Homey : Réglages → API Keys. Droits suffisants : lecture des dashboards, appareils, zones, flows, et contrôle des appareils.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error {
                Label(error, systemImage: "xmark.octagon.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                // Pour essayer sans Homey (et pour la revue de l'App Store).
                Button("Essayer sans Homey") { model.startDemo() }
                    .buttonStyle(.link)
                    .help("Une maison fictive, pour découvrir Lucarne")
                Spacer()
                if isTesting { ProgressView().controlSize(.small) }
                Button("Se connecter") { Task { await submit() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isTesting || urlText.isEmpty || token.isEmpty)
            }
        }
        // Recherche mDNS tant que le formulaire est affiché ; s'arrête avec la vue.
        .task { await discover() }
    }

    // MARK: Découverte mDNS

    @ViewBuilder
    private var discoverySection: some View {
        if discovered.isEmpty {
            HStack(spacing: 6) {
                if searchTimedOut {
                    Image(systemName: "antenna.radiowaves.left.and.right.slash")
                        .foregroundStyle(.secondary)
                    Text("Aucune Homey trouvée. Vérifie que Lucarne a accès au réseau local (Réglages Système → Confidentialité et sécurité → Réseau local), ou saisis l'adresse.")
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ProgressView().controlSize(.small)
                    Text("Recherche des Homey sur le réseau…")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("Trouvées sur le réseau")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(discovered) { homey in
                    DiscoveredHomeyRow(homey: homey, isSelected: isSelected(homey)) {
                        urlText = homey.url.absoluteString
                        error = nil
                    }
                }
            }
        }
    }

    private func isSelected(_ homey: DiscoveredHomey) -> Bool {
        HomeyClient.normalizedURL(from: urlText) == homey.url
    }

    private func discover() async {
        let timeout = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { searchTimedOut = true }
        }
        defer { timeout.cancel() }
        for await list in HomeyDiscovery().results() {
            discovered = list
            // Une seule Homey et aucune adresse saisie : on la présélectionne.
            if list.count == 1, urlText.trimmingCharacters(in: .whitespaces).isEmpty {
                urlText = list[0].url.absoluteString
            }
        }
    }

    private func submit() async {
        isTesting = true
        error = nil
        defer { isTesting = false }
        do {
            try await model.connect(urlText: urlText, token: token)
            token = ""
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Homey") {
                if model.usesEnvironmentCredentials {
                    LabeledContent("Connexion", value: "Variables d'environnement")
                    LabeledContent("Adresse", value: model.homeyURL?.absoluteString ?? "—")
                } else if model.phase == .needsSetup {
                    ConnectionForm()
                } else if model.isDemo {
                    LabeledContent("Connexion", value: "Maison de démonstration")
                    Button("Quitter la démo et connecter ma Homey") { model.disconnect() }
                } else {
                    LabeledContent("Adresse", value: model.homeyURL?.absoluteString ?? "—")
                    LabeledContent("Clé API", value: "Enregistrée dans le Trousseau")
                    Button("Se déconnecter", role: .destructive) { model.disconnect() }
                }
            }
            if model.dashboards.count > 1 {
                Section {
                    ForEach(model.dashboards) { dashboard in
                        Toggle(dashboard.name, isOn: Binding(
                            get: { !model.hiddenDashboardIDs.contains(dashboard.id) },
                            set: { shown in
                                if shown { model.hiddenDashboardIDs.remove(dashboard.id) }
                                else { model.hiddenDashboardIDs.insert(dashboard.id) }
                            }
                        ))
                        // Au moins un dashboard reste affiché.
                        .disabled(!model.hiddenDashboardIDs.contains(dashboard.id) && model.visibleDashboards.count == 1)
                    }
                } header: {
                    Text("Dashboards affichés")
                } footer: {
                    Text("Dans le panneau : menu du titre, ⌘1…⌘9, flèches ← →, ou balayage à deux doigts.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Démarrage et raccourci") {
                LaunchAtLoginToggle()
                Toggle("Ouvrir le panneau avec \(GlobalHotKey.label)", isOn: $model.hotKeyEnabled)
                Text("Le raccourci marche depuis n'importe quelle app.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Barre de menus") {
                Toggle("Afficher la puissance instantanée", isOn: $model.showPowerInMenuBar)
                Text("Utilise le premier widget « énergie » du dashboard affiché.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Interrupteur « ouvrir à l'ouverture de session », relu depuis macOS (l'utilisateur peut le changer
/// dans Réglages Système).
struct LaunchAtLoginToggle: View {
    @State private var enabled = LaunchAtLogin.isEnabled
    @State private var error: String?

    var body: some View {
        Toggle("Ouvrir Lucarne à l'ouverture de session", isOn: Binding(
            get: { enabled },
            set: { value in
                do {
                    try LaunchAtLogin.set(value)
                    error = nil
                } catch {
                    self.error = error.localizedDescription
                }
                enabled = LaunchAtLogin.isEnabled
            }
        ))
        if LaunchAtLogin.needsApproval {
            Text("À valider dans Réglages Système › Général › Ouverture.").font(.caption).foregroundStyle(.orange)
        }
        if let error {
            Text(error).font(.caption).foregroundStyle(.red)
        }
    }
}

/// Ligne cliquable d'une Homey trouvée par mDNS.
struct DiscoveredHomeyRow: View {
    let homey: DiscoveredHomey
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "house")
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(homey.name).font(.callout.weight(.medium))
                    Text([homey.modelDescription, homey.version.map { "v\($0)" }, homey.url.host()]
                        .compactMap { $0 }
                        .joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.05))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
