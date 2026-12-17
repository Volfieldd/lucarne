import AppKit
import HomeyKit
import Observation
import OSLog
import SwiftUI

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    enum Phase: Equatable {
        case needsSetup
        case loading
        case ready
        case failed(String)
    }

    private(set) var phase: Phase = .needsSetup
    private(set) var snapshot = HomeySnapshot()
    private(set) var lastRefresh: Date?
    private(set) var isRefreshing = false
    private(set) var usesEnvironmentCredentials = false
    private(set) var homeyURL: URL?
    var actionError: String?
    /// Ambiances, variables, flows, météo… demandés par les widgets du dashboard affiché.
    private(set) var extras = DashboardExtras()
    @ObservationIgnored private var extrasFetchedAt: [ExtraKind: Date] = [:]
    @ObservationIgnored private var images: [String: (version: Double, image: NSImage)] = [:]
    /// Courbes Insights des widgets du dashboard affiché, par logId.
    private(set) var insights: [String: [InsightPoint]] = [:]

    var selectedDashboardID: String? {
        didSet {
            // Les captures de développement ne changent pas le dashboard retenu de l'utilisateur.
            if previewDashboard == nil { UserDefaults.standard.set(selectedDashboardID, forKey: "selectedDashboardID") }
            guard oldValue != selectedDashboardID else { return }
            if let current = currentDashboard {
                let position = (visibleDashboards.firstIndex { $0.id == current.id } ?? 0) + 1
                navigationLog.notice("Affiché : « \(current.name, privacy: .public) » (\(position)/\(self.visibleDashboards.count))")
            }
            updateRealtimeSubscriptions()
            if let client {
                Task {
                    await refreshInsightsIfNeeded(client, force: true)
                    await refreshExtras(client)
                }
            }
        }
    }

    /// Dashboards masqués dans le panneau (réglages).
    var hiddenDashboardIDs: Set<String> {
        didSet {
            UserDefaults.standard.set(Array(hiddenDashboardIDs), forKey: "hiddenDashboardIDs")
            // Le dashboard affiché vient d'être masqué : on retient franchement le premier visible, pour que
            // `selectedDashboardID` recharge ses courbes et ses données (sinon : vides jusqu'à 5 minutes).
            if let selected = selectedDashboardID, hiddenDashboardIDs.contains(selected),
               let fallback = currentDashboard, fallback.id != selected {
                selectedDashboardID = fallback.id // met aussi à jour les abonnements temps réel
            } else {
                updateRealtimeSubscriptions()
            }
        }
    }

    /// Raccourci global Contrôle + Option + H pour ouvrir le panneau.
    var hotKeyEnabled: Bool {
        didSet {
            UserDefaults.standard.set(hotKeyEnabled, forKey: "hotKeyEnabled")
            GlobalHotKey.shared.setEnabled(hotKeyEnabled)
        // Développement : LUCARNE_TEST_TOGGLE=1 ouvre le panneau comme le raccourci, 6 s après le lancement.
        if ProcessInfo.processInfo.environment["LUCARNE_TEST_TOGGLE"] == "1" {
            Task { try? await Task.sleep(for: .seconds(6)); PanelToggle.toggle() }
        }
        }
    }

    var showPowerInMenuBar: Bool {
        didSet { UserDefaults.standard.set(showPowerInMenuBar, forKey: "showPowerInMenuBar") }
    }

    @ObservationIgnored private var client: HomeyClient?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var pendingTargets: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var pendingTargetTokens: [String: UUID] = [:]
    @ObservationIgnored private var windowObserver: NSObjectProtocol?
    @ObservationIgnored private var appLocales: [String: JSONValue] = [:]
    @ObservationIgnored private var realtime: HomeyRealtime?
    @ObservationIgnored private var realtimeTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var realtimeEverConnected = false
    @ObservationIgnored private var appListeners: [UUID: AppListener] = [:]
    /// Le flux temps réel est établi : le sondage passe à 5 minutes.
    private(set) var realtimeConnected = false
    @ObservationIgnored private var insightsFetchedAt: Date?

    /// Intervalle de rafraîchissement de secours, en attendant le temps réel par websocket.
    private let pollInterval: Duration = .seconds(30)

    init() {
        selectedDashboardID = UserDefaults.standard.string(forKey: "selectedDashboardID")
        hiddenDashboardIDs = Set(UserDefaults.standard.stringArray(forKey: "hiddenDashboardIDs") ?? [])
        // Développement : LUCARNE_PREVIEW_DASHBOARD=<id ou nom> ouvre ce dashboard (captures), sans le retenir.
        if let id = previewDashboard { selectedDashboardID = id }
        showPowerInMenuBar = UserDefaults.standard.object(forKey: "showPowerInMenuBar") as? Bool ?? true
        hotKeyEnabled = UserDefaults.standard.object(forKey: "hotKeyEnabled") as? Bool ?? true
        GlobalHotKey.shared.setEnabled(hotKeyEnabled)

        // Rafraîchit à l'ouverture du panneau (sa fenêtre devient « key »).
        windowObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.refreshIfStale() }
        }

        // Développement : LUCARNE_PREVIEW_CYCLE=<secondes> fait défiler les dashboards (vérifier la taille du panneau).
        if let seconds = ProcessInfo.processInfo.environment["LUCARNE_PREVIEW_CYCLE"].flatMap(Double.init) {
            Task { [weak self] in
                while true {
                    try? await Task.sleep(for: .seconds(seconds))
                    guard let self else { return }
                    if self.canShowDashboard(offset: 1) { self.showDashboard(offset: 1) }
                    else if let first = self.visibleDashboards.first { self.selectedDashboardID = first.id }
                }
            }
        }
        // Développement : LUCARNE_DEMO=1 ouvre la démo sans toucher aux réglages enregistrés.
        if ProcessInfo.processInfo.environment["LUCARNE_DEMO"] == "1" {
            startDemo(remember: false)
        } else if let credentials = Credentials.load() {
            configure(url: credentials.url, token: credentials.token, fromEnvironment: credentials.fromEnvironment)
        } else if UserDefaults.standard.bool(forKey: Self.demoKey) {
            startDemo()
        }
    }

    // MARK: Connexion

    /// Teste l'adresse et la clé, puis les enregistre (Trousseau) si Homey répond.
    func connect(urlText: String, token: String) async throws {
        guard let url = HomeyClient.normalizedURL(from: urlText) else {
            throw ConnectionError("Adresse invalide. Exemple : 192.168.1.42 ou http://homey.local:4859")
        }
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedToken.isEmpty else { throw ConnectionError("La clé API est vide.") }
        _ = try await HomeyClient(baseURL: url, token: trimmedToken).me()
        try Credentials.save(url: url, token: trimmedToken)
        UserDefaults.standard.removeObject(forKey: Self.demoKey)
        configure(url: url, token: trimmedToken, fromEnvironment: false)
    }

    // MARK: Démo

    private static let demoKey = "demoMode"

    /// Connecté à la maison de démonstration (aucune Homey réelle).
    var isDemo: Bool { DemoHomey.isDemo(homeyURL) }

    /// Maison fictive intégrée : pour essayer sans Homey, et pour la revue de l'App Store.
    func startDemo(remember: Bool = true) {
        DemoHomey.reset()
        if remember { UserDefaults.standard.set(true, forKey: Self.demoKey) }
        configure(url: DemoHomey.baseURL, token: DemoHomey.token, fromEnvironment: false, client: DemoHomey.client())
    }

    func disconnect() {
        UserDefaults.standard.removeObject(forKey: Self.demoKey)
        Credentials.clear()
        pollTask?.cancel()
        stopRealtime()
        client = nil
        homeyURL = nil
        snapshot = HomeySnapshot()
        WidgetWebViewCache.shared.keepOnly(instanceIds: nil)
        CameraSession.keepOnly(widgetIds: nil)
        phase = .needsSetup
    }

    private func configure(url: URL, token: String, fromEnvironment: Bool, client: HomeyClient? = nil) {
        self.client = client ?? HomeyClient(baseURL: url, token: token)
        homeyURL = url
        WidgetWebViewCache.shared.keepOnly(instanceIds: nil)
        CameraSession.keepOnly(widgetIds: nil)
        usesEnvironmentCredentials = fromEnvironment
        phase = .loading
        stopRealtime()
        pollTask?.cancel()
        pollTask = Task { [weak self, pollInterval] in
            while !Task.isCancelled {
                await self?.pollTick()
                try? await Task.sleep(for: pollInterval)
            }
        }
    }

    // MARK: Données

    var dashboards: [Dashboard] { snapshot.dashboards }

    /// Dashboards proposés dans le panneau ; tous, si l'utilisateur les a tous masqués.
    var visibleDashboards: [Dashboard] {
        let visible = dashboards.filter { !hiddenDashboardIDs.contains($0.id) }
        return visible.isEmpty ? dashboards : visible
    }

    var currentDashboard: Dashboard? {
        visibleDashboards.first { $0.id == selectedDashboardID } ?? visibleDashboards.first
    }

    /// Dashboard précédent (-1) ou suivant (+1), sans boucler.
    func showDashboard(offset: Int) {
        let list = visibleDashboards
        guard let current = currentDashboard, let index = list.firstIndex(where: { $0.id == current.id }) else { return }
        let target = index + offset
        guard list.indices.contains(target) else { return }
        selectedDashboardID = list[target].id
    }

    func canShowDashboard(offset: Int) -> Bool {
        let list = visibleDashboards
        guard let current = currentDashboard, let index = list.firstIndex(where: { $0.id == current.id }) else { return false }
        return list.indices.contains(index + offset)
    }

    /// Puissance du premier widget « énergie » du dashboard courant, pour la barre de menus.
    var menuBarPowerText: String? {
        guard showPowerInMenuBar, phase == .ready,
              let widget = currentDashboard?.widgets.first(where: { $0.kind == .energyUsage }),
              let power = snapshot.power(of: widget.data.deviceId)?.value?.doubleValue
        else { return nil }
        return PowerFormatter.compact(watts: power)
    }

    @ObservationIgnored private let previewDashboard = ProcessInfo.processInfo.environment["LUCARNE_PREVIEW_DASHBOARD"]
    @ObservationIgnored private var dashboardsSignature = ""
    @ObservationIgnored private var diagnosticDone = false

    /// Développement : LUCARNE_DIAG=1 note dans le journal la structure (sans les textes) des widgets inconnus
    /// et des routes en lecture seule dont ils dépendent.
    private func runDiagnostic(_ client: HomeyClient) async {
        let log = Logger(subsystem: "app.lucarne.mac", category: "diagnostic")
        var seen = Set<String>()
        for widget in snapshot.dashboards.flatMap(\.widgets) where widget.kind == .unknown && seen.insert(widget.type).inserted {
            if let raw = widget.raw { log.notice("widget \(widget.type, privacy: .public) = \(JSONShape.describe(raw), privacy: .public)") }
        }
        let routes = [
            "/api/manager/moods/mood", "/api/manager/logic/variable", "/api/manager/flow/flow", "/api/manager/flow/advancedflow",
            "/api/manager/energy/price/electricity/dynamic", "/api/manager/energy/price/electricity/type", "/api/manager/energy/currency",
            "/api/manager/weather/weather", "/api/manager/weather/forecast/hourly",
            "/api/manager/notifications/notification", "/api/manager/users/user", "/api/manager/images/image",
            "/api/manager/dashboards/widgetstore",
        ]
        for route in routes {
            do {
                let value = try await client.getJSON(route)
                let text = JSONShape.describe(value)
                // Le journal tronque vers 1 000 caractères : on découpe.
                var index = text.startIndex
                var part = 1
                while index < text.endIndex {
                    let end = text.index(index, offsetBy: 900, limitedBy: text.endIndex) ?? text.endIndex
                    log.notice("\(route, privacy: .public) [\(part)] \(String(text[index..<end]), privacy: .public)")
                    index = end
                    part += 1
                }
            } catch {
                log.notice("\(route, privacy: .public) → \(error.localizedDescription, privacy: .public)")
            }
        }
        // Appareils utilisés par les widgets inconnus (enceintes, caméras, capteurs…) : leurs capabilities.
        var deviceIds = Set<String>()
        for widget in snapshot.dashboards.flatMap(\.widgets) where widget.kind == .unknown {
            for key in ["speakerId", "lightId", "deviceId"] { if let id = widget.rawData?.objectValue?[key]?.stringValue { deviceIds.insert(id) } }
            for key in ["lightIds", "deviceIds"] { for id in widget.rawData?.objectValue?[key]?.arrayValue ?? [] { if let id = id.stringValue { deviceIds.insert(id) } } }
        }
        for id in deviceIds.sorted() {
            guard let device = snapshot.devices[id] else { log.notice("appareil \(id, privacy: .public) absent"); continue }
            let caps = device.capabilitiesObj.keys.sorted().joined(separator: ",")
            log.notice("appareil \(id.prefix(8), privacy: .public) classe \(device.deviceClass ?? "-", privacy: .public) : \(caps, privacy: .public)")
        }
        do {
            let raw = try await client.getJSON("/api/manager/devices/device")
            for id in deviceIds.sorted() {
                guard let device = raw.objectValue?[id]?.objectValue else { continue }
                for key in ["images", "videos", "ui", "uiIndicator"] where device[key] != nil {
                    log.notice("appareil \(id.prefix(8), privacy: .public) \(key, privacy: .public) = \(JSONShape.describe(device[key]!), privacy: .public)")
                }
            }
        } catch {}
        // Formats précis : contrôles de zone et capteurs (identifiants), état de la note (structure seule).
        for widget in snapshot.dashboards.flatMap(\.widgets) {
            for key in ["controls", "capabilitiesIds"] {
                for item in widget.rawData?.objectValue?[key]?.arrayValue ?? [] {
                    let text = item.stringValue ?? ""
                    let suffix = text.split(separator: ":", maxSplits: 1).last.map(String.init) ?? ""
                    log.notice("\(widget.type, privacy: .public).\(key, privacy: .public) : <id>:\(suffix, privacy: .public)")
                }
            }
            if widget.type == "note", let state = try? await client.getJSON("/api/manager/dashboards/widgetstore/\(widget.id)/state") {
                log.notice("note état = \(JSONShape.describe(state), privacy: .public)")
            }
        }
        if let prices = try? await client.getJSON("/api/manager/energy/price/electricity/dynamic?date=2026-12-17") {
            log.notice("prix dynamiques = \(JSONShape.describe(prices), privacy: .public)")
        }
        log.notice("Diagnostic terminé")
    }

    /// Journal : la liste des dashboards et de leurs widgets, à chaque changement (types inconnus signalés).
    private func logDashboardsIfChanged() {
        let lines = snapshot.dashboards.enumerated().map { index, dashboard in
            let kinds = dashboard.widgets.map { widget -> String in
                if let id = widget.data.deviceId, snapshot.devices[id] == nil {
                    return "\(widget.type) (appareil \(id) absent des \(snapshot.devices.count) appareils)"
                }
                // Pour les types inconnus ou récents : les noms des champs (et leur type), jamais les valeurs.
                let fields = widget.rawData?.objectValue?.map { key, value in "\(key):\(Self.jsonKind(value))" }.sorted().joined(separator: " ") ?? ""
                switch widget.kind {
                case .unknown: return "\(widget.type) (non pris en charge) {\(fields)}"
                case .devicesZone: return "\(widget.type) {\(fields)}"
                default: return widget.type
                }
            }
            return "\(index + 1). « \(dashboard.name) » \(dashboard.columns.count) colonne(s) : \(kinds.joined(separator: ", "))"
        }
        let signature = lines.joined(separator: "\n")
        guard signature != dashboardsSignature else { return }
        dashboardsSignature = signature
        // Une ligne par widget : le journal tronque les messages longs (~1 000 caractères).
        navigationLog.notice("\(self.snapshot.dashboards.count) dashboard(s)")
        for (index, dashboard) in snapshot.dashboards.enumerated() {
            navigationLog.notice("\(index + 1). « \(dashboard.name, privacy: .public) » : \(dashboard.widgets.count) widget(s)")
            for widget in dashboard.widgets {
                let fields = widget.rawData?.objectValue?.map { key, value in "\(key):\(Self.jsonKind(value))" }.sorted().joined(separator: " ") ?? ""
                let known = widget.kind == .unknown ? " (non pris en charge)" : ""
                navigationLog.notice("   \(widget.type, privacy: .public)\(known, privacy: .public) {\(fields, privacy: .public)}")
            }
        }
    }

    private static func jsonKind(_ value: JSONValue) -> String {
        switch value {
        case .null: "null"
        case .bool: "bool"
        case .number: "nombre"
        case .string: "texte"
        case .array(let items): "liste(\(items.count))"
        case .object: "objet"
        }
    }

    /// Avec le temps réel, le sondage n'est plus qu'un filet de sécurité (toutes les 5 minutes).
    private func pollTick() async {
        if realtimeConnected, let lastRefresh, Date().timeIntervalSince(lastRefresh) < 300 { return }
        await refresh()
    }

    func refreshIfStale() async {
        guard client != nil else { return }
        if let lastRefresh, Date().timeIntervalSince(lastRefresh) < 5 { return }
        await refresh()
    }

    func refresh() async {
        guard let client, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            // Appels en parallèle. Zones et widgets d'apps sont optionnels (la clé peut ne pas avoir ces droits).
            async let devices = client.devices()
            async let dashboards = optional { try await client.dashboards() }
            async let user = optional { try await client.me() }
            async let zones = optional { try await client.zones() }
            async let appWidgets = optional { try await client.appWidgets() }
            snapshot = HomeySnapshot(
                dashboards: await dashboards ?? [],
                devices: try await devices,
                zones: await zones ?? [:],
                user: await user,
                appWidgets: await appWidgets ?? [:]
            )
            lastRefresh = Date()
            phase = .ready
            if let wanted = previewDashboard, let match = snapshot.dashboards.first(where: { $0.name == wanted }),
               selectedDashboardID != match.id {
                selectedDashboardID = match.id
            }
            logDashboardsIfChanged()
            if ProcessInfo.processInfo.environment["LUCARNE_DIAG"] == "1", !diagnosticDone {
                diagnosticDone = true
                Task { await runDiagnostic(client) }
            }
            // Caméras : page chargée et offre WebRTC prête avant la première ouverture du panneau.
            CameraSession.prewarm(snapshot, currentDashboard: currentDashboard)
            // Widgets web retirés des dashboards : on libère leur page.
            WidgetWebViewCache.shared.keepOnly(instanceIds: Set(snapshot.dashboards.flatMap { $0.widgets.map(\.id) }))
            startRealtimeIfNeeded(client)
            updateRealtimeSubscriptions()
            await refreshInsightsIfNeeded(client)
            await refreshExtras(client)
        } catch {
            // Une erreur passagère ne doit pas effacer un écran déjà affiché.
            if phase != .ready { phase = .failed(error.localizedDescription) }
        }
    }

    /// Les courbes changent lentement : une mise à jour toutes les 5 minutes suffit.
    private func refreshInsightsIfNeeded(_ client: HomeyClient, force: Bool = false) async {
        if !force, let insightsFetchedAt, Date().timeIntervalSince(insightsFetchedAt) < 300 { return }
        insightsFetchedAt = Date()
        let charts = (currentDashboard?.widgets ?? []).filter { $0.kind == .insightsChartLine }
        for widget in charts {
            guard let logId = widget.data.logId else { continue }
            if let points = try? await client.insightsEntries(logId: logId, resolution: widget.data.resolution ?? "last24Hours") {
                insights[logId] = points
            }
        }
    }

    /// Charge ce que demandent les widgets du dashboard affiché. Notifications et prix bougent vite (1 min),
    /// le reste toutes les 5 minutes ; `force` recharge tout de suite.
    func refreshExtras(_ client: HomeyClient, force: Set<ExtraKind> = []) async {
        guard let dashboard = currentDashboard else { return }
        for kind in dashboard.extraNeeds.sorted(by: { "\($0)" < "\($1)" }) {
            let maxAge: TimeInterval = (kind == .notifications || kind == .prices || kind == .notes) ? 60 : 300
            if !force.contains(kind), let fetched = extrasFetchedAt[kind], Date().timeIntervalSince(fetched) < maxAge { continue }
            extrasFetchedAt[kind] = Date()
            do {
                switch kind {
                case .moods: extras.moods = ExtrasParser.moods(try await client.getJSON("/api/manager/moods/mood"))
                case .variables: extras.variables = ExtrasParser.variables(try await client.getJSON("/api/manager/logic/variable"))
                case .flows:
                    var flows = ExtrasParser.flows(try await client.getJSON("/api/manager/flow/flow"), advanced: false)
                    let advanced = ExtrasParser.flows(try await client.getJSON("/api/manager/flow/advancedflow"), advanced: true)
                    flows.merge(advanced) { simple, _ in simple }
                    extras.flows = flows
                case .weather: extras.weather = ExtrasParser.weather(try await client.getJSON("/api/manager/weather/weather"))
                case .notifications:
                    extras.notifications = ExtrasParser.notifications(try await client.getJSON("/api/manager/notifications/notification"))
                case .people: extras.people = ExtrasParser.people(try await client.getJSON("/api/manager/users/user"))
                case .prices:
                    let formatter = DateFormatter()
                    formatter.calendar = Calendar(identifier: .gregorian)
                    formatter.locale = Locale(identifier: "en_US_POSIX")
                    formatter.dateFormat = "yyyy-MM-dd"
                    let day = formatter.string(from: Date())
                    extras.prices = ExtrasParser.prices(try await client.getJSON("/api/manager/energy/price/electricity/dynamic?date=\(day)"))
                case .notes:
                    for widget in dashboard.widgets where widget.kind == .note {
                        let state = try await client.getJSON("/api/manager/dashboards/widgetstore/\(widget.id)/state")
                        extras.notes[widget.id] = ExtrasParser.note(state) ?? ""
                    }
                }
            } catch {
                widgetLog.error("Chargement \(String(describing: kind), privacy: .public) : \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: Vidéo

    /// Négociation WebRTC d'une caméra (voir CameraSession).
    func videoOffer(videoId: String, sdp: String) async throws -> VideoAnswer {
        guard let client else { throw HomeyError.invalidResponse }
        return try await client.videoOffer(videoId: videoId, sdp: sdp)
    }

    func videoKeepAlive(videoId: String, streamId: String) async throws {
        guard let client else { throw HomeyError.invalidResponse }
        try await client.videoKeepAlive(videoId: videoId, streamId: streamId)
    }

    /// Image de la Homey (pochette d'album…), gardée en mémoire tant que sa version ne change pas.
    func image(path: String, version: Double) async -> NSImage? {
        if let cached = images[path], cached.version == version { return cached.image }
        guard let client, let data = try? await client.data(path: path), let image = NSImage(data: data) else {
            return images[path]?.image
        }
        images[path] = (version, image)
        return image
    }

    private func optional<T: Sendable>(_ body: @Sendable () async throws -> T) async -> T? {
        try? await body()
    }

    // MARK: Actions

    /// Bascule une capability booléenne (onoff…), avec mise à jour immédiate de l'interface.
    func toggle(_ device: Device, capability: Capability) {
        let newValue = JSONValue.bool(!(capability.value?.boolValue ?? false))
        send(device.id, capability.id, newValue)
    }

    /// Change une capability (volume, variateur, lecture…), avec mise à jour immédiate de l'interface.
    func set(_ device: Device, _ capabilityId: String, _ value: JSONValue) {
        send(device.id, capabilityId, value)
    }

    /// Lance un flow (ou un advanced flow). Renvoie false en cas d'échec (message dans actionError).
    func trigger(_ flow: FlowItem) async -> Bool {
        await perform { try await $0.triggerFlow(id: flow.id, advanced: flow.advanced) }
    }

    /// Active une ambiance.
    func activate(_ mood: Mood) async -> Bool {
        await perform { try await $0.setMood(id: mood.id) }
    }

    /// Change une variable Logique (affichage immédiat, rechargée en cas d'échec).
    func setVariable(_ variable: LogicVariable, to value: JSONValue) {
        extras.variables[variable.id]?.value = value
        Task {
            let ok = await perform { try await $0.setVariable(id: variable.id, value: value) }
            if !ok, let client { await refreshExtras(client, force: [.variables]) }
        }
    }

    private func perform(_ action: @escaping (HomeyClient) async throws -> Void) async -> Bool {
        guard let client else { return false }
        do {
            try await action(client)
            actionError = nil
            return true
        } catch {
            actionError = error.localizedDescription
            return false
        }
    }

    /// Allume tout si tout est éteint, sinon éteint tout (comme le widget « lumières » du mobile).
    func toggleLights(_ lights: [Device]) {
        let turnOn = !lights.contains { $0.isOn == true }
        for light in lights { send(light.id, "onoff", .bool(turnOn)) }
    }

    /// Ajuste une consigne ; l'envoi à Homey est différé pour regrouper les clics successifs.
    func adjustTarget(_ device: Device, by delta: Double) {
        guard let target = device.capability("target_temperature"),
              let current = target.value?.doubleValue else { return }
        let value = min(target.max ?? 35, max(target.min ?? 5, current + delta))
        snapshot.apply(deviceId: device.id, capabilityId: target.id, value: .number(value))
        pendingTargets[device.id]?.cancel()
        let token = UUID()
        pendingTargetTokens[device.id] = token
        pendingTargets[device.id] = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            await self?.push(device.id, target.id, .number(value))
            self?.finishTarget(device.id, token: token)
        }
    }

    /// Applique directement une consigne (préréglage confort / éco…).
    func setTarget(_ device: Device, to value: Double) {
        guard let target = device.capability("target_temperature") else { return }
        pendingTargets[device.id]?.cancel()
        pendingTargets[device.id] = nil
        pendingTargetTokens[device.id] = nil
        send(device.id, target.id, .number(value))
    }

    private func finishTarget(_ deviceId: String, token: UUID) {
        guard pendingTargetTokens[deviceId] == token else { return }
        pendingTargets[deviceId] = nil
        pendingTargetTokens[deviceId] = nil
    }

    func toggleLight(_ device: Device) {
        guard let onoff = device.capability("onoff") else { return }
        toggle(device, capability: onoff)
    }

    // MARK: Widgets d'apps

    func appWidgetPageURL(_ ref: AppWidgetRef, instanceId: String) -> URL? {
        client?.appWidgetPageURL(ref, instanceId: instanceId)
    }

    private var languageCode: String {
        Locale.current.language.languageCode?.identifier ?? "en"
    }

    /// Répond aux messages CrossFrame d'un widget d'app (voir WidgetWebView).
    func handleWidgetMessage(_ event: String, data: JSONValue, widget: DashboardWidget, ref: AppWidgetRef) async throws -> JSONValue {
        guard let client else { throw ConnectionError("Pas de connexion à Homey.") }
        switch event {
        case "getInitialData":
            let appWidget = widget.data.appWidgetId.flatMap { snapshot.appWidgets[$0] }
            let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return .object([
                "settings": widget.data.settings ?? .object([:]),
                "deviceIds": .array((widget.data.deviceIds ?? []).map(JSONValue.string)),
                "transparent": .bool(appWidget?.transparent ?? false),
                "locales": await locales(for: ref.appId, client: client),
                "language": .string(languageCode),
                "devmode": .bool(false),
                "fontScale": .number(0.85),
                "isDarkMode": .bool(isDark),
            ])
        case "api":
            guard case .object(let call) = data, let method = call["method"]?.stringValue,
                  let path = call["path"]?.stringValue else { throw ConnectionError("Appel de widget invalide.") }
            let shownPath = path.split(separator: "?").first.map(String.init) ?? path
            do {
                let result = try await client.widgetAPI(ref, method: method, path: path, body: call["body"])
                widgetLog.notice("api \(method, privacy: .public) \(ref.widgetId, privacy: .public)\(shownPath, privacy: .public) → OK")
                return result
            } catch {
                widgetLog.error("api \(method, privacy: .public) \(ref.widgetId, privacy: .public)\(shownPath, privacy: .public) → \(error.localizedDescription, privacy: .public)")
                throw error
            }
        case "popup":
            if case .object(let call) = data, let text = call["url"]?.stringValue, let url = URL(string: text) {
                NSWorkspace.shared.open(url)
            }
            return .null
        case "shortPressHapticFeedback":
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            return .null
        default:
            // setHeight (géré par la vue), emit ; registerRealtimeListener est traité par la vue.
            return .null
        }
    }

    /// Traductions de l'app, en cache. Si la réponse est rangée par langue, on prend celle de l'utilisateur.
    private func locales(for appId: String, client: HomeyClient) async -> JSONValue {
        if let cached = appLocales[appId] { return cached }
        var value = (try? await client.appLocales(appId: appId)) ?? .object([:])
        if case .object(let byLanguage) = value {
            if let own = byLanguage[languageCode], case .object = own { value = own }
            else if byLanguage["widget"] == nil, let english = byLanguage["en"], case .object = english { value = english }
        }
        appLocales[appId] = value
        return value
    }

    // MARK: Temps réel

    private func startRealtimeIfNeeded(_ client: HomeyClient) {
        // La démo n'a pas de flux temps réel : les actions relisent l'état.
        guard !isDemo else { return }
        // realtimeTasks n'est vide qu'avant le premier démarrage : deux rafraîchissements rapprochés
        // ne doivent pas ouvrir deux connexions (realtime n'est connu qu'après la lecture de l'id).
        guard realtime == nil, realtimeTasks.isEmpty else { return }
        let task = Task { [weak self] in
            let homeyId = await client.homeyId()
            let realtime = client.realtime(homeyId: homeyId)
            guard let self, !Task.isCancelled else { return }
            self.realtime = realtime
            self.listen(to: realtime)
            await realtime.start()
            self.updateRealtimeSubscriptions()
        }
        realtimeTasks.append(task)
    }

    private func listen(to realtime: HomeyRealtime) {
        realtimeTasks.append(Task { [weak self] in
            for await event in realtime.events {
                self?.apply(event)
            }
        })
        realtimeTasks.append(Task { [weak self] in
            for await status in realtime.statuses {
                guard let self else { return }
                let wasConnected = self.realtimeConnected
                self.realtimeConnected = status == .connected
                // Après une coupure, on relit tout pour rattraper les changements manqués.
                if status == .connected, !wasConnected, self.realtimeEverConnected {
                    await self.refresh()
                }
                if status == .connected { self.realtimeEverConnected = true }
            }
        })
    }

    private func stopRealtime() {
        realtimeTasks.forEach { $0.cancel() }
        realtimeTasks = []
        if let realtime { Task { await realtime.stop() } }
        realtime = nil
        realtimeConnected = false
        realtimeEverConnected = false
    }

    private func updateRealtimeSubscriptions() {
        guard let realtime else { return }
        // Le dashboard affiché, plus les apps des widgets web des autres dashboards : gardés en mémoire,
        // ils doivent rester à jour pour le retour.
        var uris = snapshot.realtimeURIs(for: currentDashboard)
        for dashboard in visibleDashboards where dashboard.id != currentDashboard?.id {
            uris.formUnion(snapshot.realtimeURIs(for: dashboard).filter { $0.hasPrefix("homey:app:") })
        }
        Task { await realtime.setSubscriptions(uris) }
    }

    private func apply(_ event: RealtimeEvent) {
        if event.uri.hasPrefix("homey:device:") {
            guard event.name == "capability", let data = event.data.objectValue,
                  let capabilityId = data["capabilityId"]?.stringValue, let value = data["value"] else { return }
            let deviceId = String(event.uri.dropFirst("homey:device:".count))
            // Pendant un réglage de consigne en cours, la valeur affichée est celle de l'utilisateur.
            if capabilityId == "target_temperature", pendingTargets[deviceId] != nil { return }
            snapshot.apply(deviceId: deviceId, capabilityId: capabilityId, value: value)
        } else if event.uri.hasPrefix("homey:app:") {
            let appId = String(event.uri.dropFirst("homey:app:".count))
            let listeners = appListeners.values.filter { $0.appId == appId && $0.event == event.name }
            if !listeners.isEmpty {
                widgetLog.notice("« \(event.name, privacy: .public) » transmis à \(listeners.count) widget(s)")
            }
            for listener in listeners { listener.deliver(event.data) }
        }
    }

    /// Un widget d'app écoute un événement temps réel de son app (`Homey.on(nom, …)`).
    func addAppListener(appId: String, event: String, deliver: @escaping @MainActor (JSONValue) -> Void) -> UUID {
        let id = UUID()
        appListeners[id] = AppListener(appId: appId, event: event, deliver: deliver)
        return id
    }

    func removeAppListeners(_ ids: [UUID]) {
        for id in ids { appListeners[id] = nil }
    }

    func openHomeyWebApp() {
        NSWorkspace.shared.open(URL(string: "https://my.homey.app")!)
    }

    private func send(_ deviceId: String, _ capabilityId: String, _ value: JSONValue) {
        snapshot.apply(deviceId: deviceId, capabilityId: capabilityId, value: value)
        Task { await push(deviceId, capabilityId, value) }
    }

    private func push(_ deviceId: String, _ capabilityId: String, _ value: JSONValue) async {
        guard let client else { return }
        do {
            try await client.setCapability(deviceId: deviceId, capabilityId: capabilityId, value: value)
            actionError = nil
        } catch {
            actionError = error.localizedDescription
            await refresh() // revient à l'état réel
        }
    }
}

struct AppListener {
    let appId: String
    let event: String
    let deliver: @MainActor (JSONValue) -> Void
}

struct ConnectionError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum PowerFormatter {
    /// « 850 W », « 2,3 kW ».
    static func compact(watts: Double) -> String {
        if abs(watts) >= 1000 {
            return (watts / 1000).formatted(.number.precision(.fractionLength(1))) + " kW"
        }
        return watts.formatted(.number.precision(.fractionLength(0))) + " W"
    }
}
