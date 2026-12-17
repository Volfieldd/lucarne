import Charts
import HomeyKit
import SwiftUI
import WebKit

// Cartes des widgets ajoutés avec le dashboard « tous les widgets » : appareils, flows, ambiances, enceintes,
// lumières, variables, prix, caméra, piles, météo, capteurs, personnes, notifications, page web, note,
// contrôles de zone, raccourcis. Même style que les autres : modules gris, couleur pour ce qui est actif.

private let twoColumns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

/// Fond d'une pastille (appareil, flow, ambiance…).
private struct PillBackground: View {
    var active = false
    var tint: Color = CardTint.device
    var hovering = false
    var body: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(active ? tint.opacity(0.18) : Color.primary.opacity(hovering ? 0.08 : 0.05))
    }
}

// MARK: - Appareils (favoris, liste, zone)

struct DeviceGridCard: View {
    let title: String
    var systemImage = "square.grid.2x2"
    let devices: [Device]

    var body: some View {
        let onCount = devices.filter(\.quickActionIsOn).count
        Module(title: title, systemImage: systemImage, iconTint: onCount > 0 ? CardTint.device : nil) {
            if devices.isEmpty {
                Caption(text: "Aucun appareil")
            } else {
                LazyVGrid(columns: twoColumns, spacing: 6) {
                    ForEach(devices) { DevicePill(device: $0) }
                }
                .padding(.top, 4)
            }
        }
    }
}

struct DeviceListWidgetCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        switch widget.kind {
        case .devicesFavorites:
            DeviceGridCard(title: widget.displayTitle("Appareils favoris"), systemImage: "star", devices: model.snapshot.favoriteDevices)
        default:
            DeviceGridCard(title: widget.displayTitle("Appareils"),
                           devices: widget.strings("deviceIds").compactMap { model.snapshot.devices[$0] })
        }
    }
}

// MARK: - Flows et ambiances

/// Pastille d'action : un clic lance, puis ✓ (ou ✗) pendant un instant.
private struct ActionPill: View {
    let title: String
    let systemImage: String
    var tint: Color = CardTint.device
    var enabled = true
    let action: () async -> Bool

    @State private var state: State = .idle
    @State private var hovering = false
    private enum State { case idle, running, done, failed }

    var body: some View {
        Button {
            guard state != .running else { return }
            state = .running
            Task {
                state = await action() ? .done : .failed
                try? await Task.sleep(for: .seconds(1.5))
                state = .idle
            }
        } label: {
            HStack(spacing: 6) {
                Group {
                    switch state {
                    case .idle: Image(systemName: systemImage).foregroundStyle(tint)
                    case .running: ProgressView().controlSize(.mini)
                    case .done: Image(systemName: "checkmark").foregroundStyle(CardTint.export)
                    case .failed: Image(systemName: "xmark").foregroundStyle(CardTint.alert)
                    }
                }
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 14)
                Text(title).font(.system(size: 12)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PillBackground(active: state == .done, tint: tint, hovering: hovering && enabled))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.5)
        .onHover { hovering = $0 }
        .help(title)
    }
}

struct FlowsCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        let ids = widget.kind == .flowsFavorites ? (model.snapshot.user?.properties?.favoriteFlows ?? []) : widget.strings("flowIds")
        let flows = ids.compactMap { model.extras.flows[$0] }
        Module(title: widget.displayTitle(widget.kind == .flowsFavorites ? "Flows favoris" : "Flows"), systemImage: "play.square") {
            if flows.isEmpty {
                Caption(text: ids.isEmpty ? "Aucun flow favori" : "Chargement…")
            } else {
                LazyVGrid(columns: twoColumns, spacing: 6) {
                    ForEach(flows) { flow in
                        ActionPill(title: flow.name, systemImage: "play.fill", enabled: flow.enabled && flow.triggerable) {
                            await model.trigger(flow)
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
    }
}

struct MoodsCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        let moods: [Mood] = {
            switch widget.kind {
            case .moodsFavorites: return (model.snapshot.user?.properties?.favoriteMoods ?? []).compactMap { model.extras.moods[$0] }
            case .moodsZone:
                let zone = widget.data.zoneId
                return model.extras.moods.values.filter { $0.zone == zone }
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            default: return widget.strings("moodIds").compactMap { model.extras.moods[$0] }
            }
        }()
        let fallback = widget.kind == .moodsZone ? model.snapshot.zoneName(widget.data.zoneId) ?? "Ambiances" : "Ambiances"
        Module(title: widget.displayTitle(fallback), systemImage: "sparkles") {
            if moods.isEmpty {
                Caption(text: "Aucune ambiance")
            } else {
                LazyVGrid(columns: twoColumns, spacing: 6) {
                    ForEach(moods) { mood in
                        ActionPill(title: mood.name, systemImage: "sparkles", tint: CardTint.light) { await model.activate(mood) }
                    }
                }
                .padding(.top, 4)
            }
        }
    }
}

// MARK: - Enceinte

struct SpeakerCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget
    @State private var volume: Double?
    @State private var art: NSImage?

    var body: some View {
        let large = widget.kind == .speakerLarge
        if let speaker = model.snapshot.device(widget.string("speakerId")) {
            let playing = speaker.capability("speaker_playing")?.value?.boolValue == true
            let track = speaker.capability("speaker_track")?.value?.stringValue
            let artist = speaker.capability("speaker_artist")?.value?.stringValue
            Module(title: widget.displayTitle(speaker.name), systemImage: "hifispeaker",
                   iconTint: playing ? CardTint.device : nil, dimmed: !speaker.available) {
                HStack(spacing: 9) {
                    artwork(size: large ? 52 : 34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track?.isEmpty == false ? track! : (playing ? "Lecture" : "À l'arrêt"))
                            .font(.system(size: large ? 13 : 12, weight: .semibold)).lineLimit(1)
                        if let artist, !artist.isEmpty { Caption(text: artist) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 2)
                HStack(spacing: large ? 14 : 8) {
                    if large { control("backward.fill") { model.set(speaker, "speaker_prev", .bool(true)) } }
                    control(playing ? "pause.fill" : "play.fill") { model.set(speaker, "speaker_playing", .bool(!playing)) }
                    control("forward.fill") { model.set(speaker, "speaker_next", .bool(true)) }
                    if large, speaker.capability("volume_set") != nil {
                        Image(systemName: "speaker.wave.1").font(.system(size: 10)).foregroundStyle(.secondary)
                        Slider(value: Binding(
                            get: { volume ?? speaker.capability("volume_set")?.value?.doubleValue ?? 0 },
                            set: { volume = $0 }
                        ), in: 0...1) { editing in
                            if !editing, let volume { model.set(speaker, "volume_set", .number(volume)); self.volume = nil }
                        }
                        .controlSize(.mini)
                    }
                }
                .padding(.top, 4)
            }
            .task(id: "\(speaker.albumArt?.path ?? "")|\(speaker.albumArt?.version ?? 0)|\(track ?? "")") {
                if let ref = speaker.albumArt { art = await model.image(path: ref.path, version: ref.version) } else { art = nil }
            }
        } else {
            MissingDeviceCard(title: widget.displayTitle("Enceinte"))
        }
    }

    private func artwork(size: CGFloat) -> some View {
        Group {
            if let art {
                Image(nsImage: art).resizable().aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "music.note").font(.system(size: size * 0.4)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.primary.opacity(0.06))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func control(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).frame(width: 22, height: 20)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Lumières (une, ou un groupe)

struct LightDeviceCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget
    @State private var dim: Double?

    var body: some View {
        if let light = model.snapshot.device(widget.string("lightId")) {
            let isOn = light.isOn == true
            let level = dim ?? light.capability("dim")?.value?.doubleValue
            Module(title: widget.displayTitle(light.name), systemImage: "lightbulb",
                   iconTint: isOn ? CardTint.light : nil, dimmed: !light.available) {
                Toggle("", isOn: Binding(get: { isOn }, set: { _ in model.toggleLight(light) }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
            } content: {
                BigValue(text: isOn ? (level.map { "\(Int(($0 * 100).rounded()))" } ?? "Allumée") : "Éteinte",
                         unit: isOn && level != nil ? "%" : nil, color: isOn ? .primary : .secondary)
                if isOn, light.capability("dim") != nil {
                    Slider(value: Binding(get: { level ?? 0 }, set: { dim = $0 }), in: 0.01...1) { editing in
                        if !editing, let dim { model.set(light, "dim", .number(dim)); self.dim = nil }
                    }
                    .controlSize(.mini)
                    .tint(CardTint.light)
                }
            }
        } else {
            MissingDeviceCard(title: widget.displayTitle("Lumière"))
        }
    }
}

struct LightGroupCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        let lights = widget.strings("lightIds").compactMap { model.snapshot.devices[$0] }
        let onCount = lights.filter { $0.isOn == true }.count
        Module(title: widget.displayTitle("Lumières") + (lights.isEmpty ? "" : " · \(onCount) sur \(lights.count)"),
               systemImage: "lightbulb.2", iconTint: onCount > 0 ? CardTint.light : nil) {
            if !lights.isEmpty {
                Button(onCount > 0 ? "Tout éteindre" : "Tout allumer") { model.toggleLights(lights) }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Color.accentColor)
            }
        } content: {
            LazyVGrid(columns: twoColumns, spacing: 6) {
                ForEach(lights) { LightPill(light: $0) }
            }
            .padding(.top, 4)
        }
    }
}

// MARK: - Variables Logique

struct LogicVariablesCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        let variables = widget.strings("variableIds").compactMap { model.extras.variables[$0] }
        Module(title: widget.displayTitle("Variables"), systemImage: "function") {
            if variables.isEmpty { Caption(text: "Chargement…") }
            VStack(spacing: 5) {
                ForEach(variables) { variable in
                    HStack(spacing: 8) {
                        Text(variable.name).font(.system(size: 12)).lineLimit(1)
                        Spacer(minLength: 4)
                        value(of: variable)
                    }
                }
            }
            .padding(.top, 2)
        }
    }

    @ViewBuilder private func value(of variable: LogicVariable) -> some View {
        switch variable.value {
        case .bool(let on):
            Toggle("", isOn: Binding(get: { on }, set: { model.setVariable(variable, to: .bool($0)) }))
                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
        case .number(let number):
            Text(number.formatted(.number.precision(.fractionLength(0...2))))
                .font(.system(size: 12, weight: .medium)).monospacedDigit()
        case .string(let text):
            Text(text.isEmpty ? "—" : text).font(.system(size: 12)).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle).help(text)
        default:
            Text("—").foregroundStyle(.secondary)
        }
    }
}

// MARK: - Prix dynamiques de l'électricité

struct DynamicPricesCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        Module(title: widget.displayTitle("Prix de l'électricité"), systemImage: "eurosign.circle") {
            if let prices = model.extras.prices {
                let now = Date()
                let current = prices.current(at: now)
                let low = prices.lowest ?? prices.intervals.map(\.value).min() ?? 0
                let high = prices.highest ?? prices.intervals.map(\.value).max() ?? 1
                BigValue(text: current.map { Self.format($0.value) } ?? "—",
                         unit: "\(prices.currency == "EUR" ? "€" : prices.currency ?? "")/\(prices.unit ?? "kWh")",
                         color: current.map { Self.tint($0.value, low: low, high: high) } ?? .primary)
                Chart(prices.intervals, id: \.start) { interval in
                    // Un rectangle par intervalle (15 min) : BarMark sur des dates donnait des barres de largeur nulle.
                    RectangleMark(xStart: .value("Début", interval.start), xEnd: .value("Fin", interval.end.addingTimeInterval(-60)),
                                  yStart: .value("Zéro", 0), yEnd: .value("Prix", interval.value))
                        .foregroundStyle(Self.tint(interval.value, low: low, high: high)
                            .opacity(current?.start == interval.start ? 1 : (interval.end < now ? 0.3 : 0.65)))
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                        AxisValueLabel(format: .dateTime.hour(.defaultDigits(amPM: .omitted)))
                    }
                }
                .chartYAxis(.hidden)
                .frame(height: 54)
                Caption(text: "min \(Self.format(low)) · max \(Self.format(high))")
            } else {
                Caption(text: "Prix dynamiques indisponibles")
            }
        }
    }

    static func format(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(3))) }

    /// Vert au plus bas, orange au plus haut.
    static func tint(_ value: Double, low: Double, high: Double) -> Color {
        let ratio = high > low ? (value - low) / (high - low) : 0.5
        return ratio < 0.33 ? CardTint.export : (ratio < 0.66 ? CardTint.light : CardTint.heat)
    }
}

// MARK: - Caméra

struct CameraCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        let device = model.snapshot.device(widget.data.deviceId)
        let title = widget.displayTitle(device?.name ?? "Caméra")
        if let video = device?.video(widget.string("deviceVideoId")), let videoId = video.streamVideoId {
            CameraPlayerCard(
                title: title,
                session: CameraSession.session(widgetId: widget.id, videoId: videoId, dataChannel: video.wantsDataChannel),
                autoplay: widget.bool("autoplay") ?? false
            )
        } else {
            Module(title: title, systemImage: "video", dimmed: true) {
                Caption(text: "Pas de flux vidéo pour cet appareil")
            }
        }
    }
}

/// Carte d'une caméra : l'image sur toute la largeur (cadre de la vidéo, 320 pt de haut au plus),
/// et par-dessus l'état (bouton de lecture, connexion, fin du direct, erreur).
struct CameraPlayerCard: View {
    let title: String
    let session: CameraSession
    let autoplay: Bool
    @State private var width: CGFloat = 356

    var body: some View {
        let playing = session.state == .playing
        Module(title: title, systemImage: playing ? "video.fill" : "video", iconTint: playing ? CardTint.alert : nil) {
            if playing {
                HStack(spacing: 2) {
                    IconButton(symbol: session.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                               help: session.muted ? "Activer le son" : "Couper le son") { session.muted.toggle() }
                    IconButton(symbol: "stop.fill", help: "Arrêter le direct") { session.stop() }
                }
            }
        } content: {
            CameraVideoView(session: session, autoplay: autoplay)
            .overlay { overlay }
            .overlay(alignment: .topLeading) {
                if session.state != .playing, let date = session.lastFrameAt {
                    Text("Image de \(date.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(.black.opacity(0.5)))
                        .padding(6)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: min(max(width / max(session.aspectRatio, 0.3), 120), 320))
            .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { width = $0 }
        }
    }

    @ViewBuilder private var overlay: some View {
        switch session.state {
        case .idle:
            CameraOverlayButton(symbol: "play.fill", label: "Voir le direct") { session.start() }
        case .connecting:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small).tint(.white)
                Text("Connexion…").font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(.black.opacity(0.55)))
        case .playing:
            EmptyView()
        case .ended(let message):
            CameraOverlayButton(symbol: "arrow.clockwise", label: "Reprendre", caption: message) { session.start() }
        case .failed(let message):
            CameraOverlayButton(symbol: "arrow.clockwise", label: "Réessayer", caption: message) { session.start() }
        }
    }
}

/// Petit bouton d'en-tête (son, arrêt).
private struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold)).frame(width: 20, height: 16)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
    }
}

private struct CameraOverlayButton: View {
    let symbol: String
    let label: String
    var caption: String?
    let action: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            if let caption {
                Text(caption).font(.system(size: 11)).foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(.black.opacity(0.5)))
            }
            Button(action: action) {
                Label(label, systemImage: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(.black.opacity(0.55)))
                    .overlay(Capsule().stroke(.white.opacity(0.25)))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Piles

struct BatteriesDevicesCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        let devices = widget.strings("deviceIds").compactMap { model.snapshot.devices[$0] }
        Module(title: widget.displayTitle("Piles"), systemImage: "battery.75",
               iconTint: devices.contains(where: \.batteryIsLow) ? CardTint.alert : nil) {
            VStack(spacing: 5) {
                ForEach(devices) { device in
                    let level = device.capability("measure_battery")?.value?.doubleValue
                    HStack(spacing: 8) {
                        Text(device.name).font(.system(size: 12)).lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: Self.symbol(level, low: device.batteryIsLow))
                            .foregroundStyle(device.batteryIsLow ? CardTint.alert : .secondary)
                        Text(level.map { "\(Int($0)) %" } ?? (device.batteryIsLow ? "Faible" : "OK"))
                            .font(.system(size: 12, weight: .medium)).monospacedDigit()
                            .foregroundStyle(device.batteryIsLow ? CardTint.alert : .primary)
                    }
                }
            }
            .padding(.top, 2)
        }
    }

    static func symbol(_ level: Double?, low: Bool) -> String {
        guard let level else { return low ? "battery.0" : "battery.100" }
        switch level {
        case ..<13: return "battery.0"
        case ..<38: return "battery.25"
        case ..<63: return "battery.50"
        case ..<88: return "battery.75"
        default: return "battery.100"
        }
    }
}

// MARK: - Météo

enum WeatherSymbol {
    static func name(_ iconId: String?) -> String {
        let id = iconId ?? ""
        let night = id.contains("night")
        if id.contains("thunder") { return "cloud.bolt.rain" }
        if id.contains("snow") || id.contains("sleet") { return "cloud.snow" }
        if id.contains("rain") || id.contains("drizzle") || id.contains("shower") { return "cloud.rain" }
        if id.contains("fog") || id.contains("mist") || id.contains("haze") { return "cloud.fog" }
        if id.contains("clouds_heavy") || id.contains("overcast") { return "cloud" }
        if id.contains("cloud") { return night ? "cloud.moon" : "cloud.sun" }
        if id.contains("clear") || id.contains("sun") { return night ? "moon.stars" : "sun.max" }
        return "cloud.sun"
    }
}

private func degrees(_ value: Double?) -> String {
    value.map { "\(Int($0.rounded()))°" } ?? "—"
}

struct WeatherCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        let weather = model.extras.weather
        Module(title: widget.displayTitle(weather?.city ?? "Météo"), systemImage: WeatherSymbol.name(weather?.iconId),
               iconTint: CardTint.chart) {
            if let weather {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    BigValue(text: weather.temperature.map { "\(Int($0.rounded()))" } ?? "—", unit: weather.units)
                    Image(systemName: WeatherSymbol.name(weather.iconId)).symbolRenderingMode(.multicolor)
                        .font(.system(size: 18))
                }
                Caption(text: [weather.state, "\(degrees(weather.min)) / \(degrees(weather.max))"].compactMap { $0 }.joined(separator: " · "))
            } else {
                Caption(text: "Chargement…")
            }
        }
    }
}

struct WeatherForecastCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        let days = Array((model.extras.weather?.daily ?? []).prefix(6))
        Module(title: widget.displayTitle("Prévisions"), systemImage: "calendar") {
            if days.isEmpty {
                Caption(text: "Chargement…")
            } else {
                HStack(spacing: 0) {
                    ForEach(days, id: \.time) { day in
                        VStack(spacing: 4) {
                            Text(day.time.formatted(.dateTime.weekday(.abbreviated)).capitalized)
                                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                            Image(systemName: WeatherSymbol.name(day.iconId)).symbolRenderingMode(.multicolor)
                                .font(.system(size: 15)).frame(height: 18)
                            Text(degrees(day.max)).font(.system(size: 12, weight: .semibold))
                            Text(degrees(day.min)).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.top, 4)
            }
        }
    }
}

// MARK: - Capteurs choisis

struct SensorsCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        let readings = model.snapshot.sensorReadings(for: widget)
        Module(title: widget.displayTitle("Capteurs"), systemImage: "sensor") {
            if readings.isEmpty { Caption(text: "Capteurs introuvables") }
            VStack(spacing: 5) {
                ForEach(readings, id: \.capability.id) { reading in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(reading.device.name).font(.system(size: 12)).lineLimit(1)
                            Caption(text: reading.capability.title ?? reading.capability.id)
                        }
                        Spacer(minLength: 4)
                        Text(reading.capability.formatted())
                            .font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                    }
                    .opacity(reading.device.available ? 1 : 0.5)
                }
            }
            .padding(.top, 2)
        }
    }
}

// MARK: - Personnes

struct UsersAvatarsCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        let people = model.extras.people
        Module(title: widget.displayTitle("Présence"), systemImage: "person.2") {
            if people.isEmpty { Caption(text: "Chargement…") }
            HStack(alignment: .top, spacing: 10) {
                ForEach(people) { person in
                    VStack(spacing: 3) {
                        avatar(person)
                            .overlay(alignment: .bottomTrailing) {
                                Group {
                                    if person.asleep {
                                        Image(systemName: "moon.fill").font(.system(size: 7)).foregroundStyle(.white)
                                            .frame(width: 11, height: 11).background(Circle().fill(Color.indigo))
                                    } else {
                                        Circle().fill(person.present ? CardTint.export : Color.gray).frame(width: 9, height: 9)
                                    }
                                }
                                .overlay(Circle().stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5))
                            }
                        Text(person.name.split(separator: " ").first.map(String.init) ?? person.name)
                            .font(.system(size: 10.5)).foregroundStyle(person.present ? .primary : .secondary).lineLimit(1)
                    }
                    .frame(width: 48)
                    .help("\(person.name) · \(person.asleep ? "endormi·e" : (person.present ? "à la maison" : "absent·e"))")
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 4)
        }
    }

    private func avatar(_ person: HomeyPerson) -> some View {
        let initials = Text(String(person.name.prefix(1)).uppercased())
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
        return Group {
            if let url = person.avatar {
                AsyncImage(url: url) { image in image.resizable().aspectRatio(contentMode: .fill) } placeholder: { initials }
            } else {
                initials
            }
        }
        .frame(width: 32, height: 32)
        .background(Circle().fill(Color.primary.opacity(0.08)))
        .clipShape(Circle())
        .opacity(person.present ? 1 : 0.6)
    }
}

// MARK: - Notifications

struct NotificationsCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        let limit = widget.kind == .notificationsLarge ? 8 : 3
        let items = Array(model.extras.notifications.prefix(limit))
        Module(title: widget.displayTitle("Notifications"), systemImage: "bell") {
            if items.isEmpty { Caption(text: "Aucune notification") }
            VStack(alignment: .leading, spacing: 7) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 1) {
                        HStack {
                            Text(item.ownerName ?? "Homey").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                            Spacer()
                            if let date = item.date {
                                Text(date, format: .relative(presentation: .named)).font(.system(size: 10.5)).foregroundStyle(.tertiary)
                            }
                        }
                        // Homey met les noms en gras façon Markdown (« **Seb** »).
                        Text((try? AttributedString(markdown: item.excerpt)) ?? AttributedString(item.excerpt))
                            .font(.system(size: 12)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.top, 2)
        }
    }
}

// MARK: - Page web

struct WebFrameCard: View {
    let widget: DashboardWidget

    var body: some View {
        let url = widget.string("url").flatMap(URL.init(string:))
        Module(title: widget.displayTitle(url?.host() ?? "Page web"), systemImage: "globe") {
            if let url {
                WebFrameView(url: url, scrolls: widget.bool("scrollEnabled") ?? true)
                    .frame(height: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.top, 2)
            } else {
                Caption(text: "Adresse manquante")
            }
        }
    }
}

private struct WebFrameView: NSViewRepresentable {
    let url: URL
    let scrolls: Bool

    func makeNSView(context: Context) -> WKWebView {
        // Sans défilement propre : la molette fait défiler le panneau.
        let webView: WKWebView = scrolls ? WKWebView() : WidgetWebView.PassthroughWebView()
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        if webView.url == nil { webView.load(URLRequest(url: url)) }
    }
}

// MARK: - Note

struct NoteCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        let text = model.extras.notes[widget.id] ?? ""
        Module(title: widget.displayTitle("Note"), systemImage: "note.text", iconTint: Self.color(widget.string("color"))) {
            if text.isEmpty {
                Caption(text: "Note vide")
            } else {
                Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        }
    }

    static func color(_ name: String?) -> Color {
        switch name {
        case "red": .red
        case "orange": .orange
        case "yellow": .yellow
        case "green": .green
        case "purple": .purple
        case "pink": .pink
        case "gray", "grey": .gray
        default: .blue
        }
    }
}

// MARK: - Contrôles de zone

struct ZoneControlsCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        let controls = model.snapshot.zoneControls(for: widget)
        Module(title: widget.displayTitle("Contrôles"), systemImage: "square.grid.3x2") {
            LazyVGrid(columns: twoColumns, spacing: 6) {
                ForEach(controls) { control in
                    ZoneControlTile(control: control, summary: model.snapshot.summary(of: control),
                                    zoneName: model.snapshot.zoneName(control.zoneId))
                }
            }
            .padding(.top, 4)
        }
    }
}

private struct ZoneControlTile: View {
    @Environment(AppModel.self) private var model
    let control: ZoneControl
    let summary: ZoneSummary
    let zoneName: String?
    @State private var hovering = false

    var body: some View {
        let (title, symbol, value, active, tint) = describe()
        let content = HStack(spacing: 7) {
            Image(systemName: symbol).symbolVariant(active ? .fill : .none)
                .font(.system(size: 12)).foregroundStyle(active ? tint : .secondary).frame(width: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 12)).lineLimit(1)
                Caption(text: value)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PillBackground(active: active, tint: tint, hovering: hovering && control.kind == "lights"))
        .contentShape(Rectangle())
        .help(zoneName.map { "\(title) · \($0)" } ?? title)

        if control.kind == "lights", !summary.devices.isEmpty {
            Button { model.toggleLights(summary.devices) } label: { content }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
        } else {
            content
        }
    }

    private func describe() -> (String, String, String, Bool, Color) {
        let count = summary.devices.count
        switch control.kind {
        case "lights":
            return ("Lumières", "lightbulb", summary.active == 0 ? "Éteintes" : "\(summary.active) sur \(count)",
                    summary.active > 0, CardTint.light)
        case "activity":
            return ("Activité", "figure.walk", summary.active > 0 ? "Mouvement" : "Calme", summary.active > 0, CardTint.device)
        case "speakers":
            return ("Enceintes", "hifispeaker", summary.active > 0 ? "En lecture" : "À l'arrêt", summary.active > 0, CardTint.device)
        case "energy":
            let text = summary.value.map { Measurement(value: $0, unit: UnitPower.watts).formatted(.measurement(width: .abbreviated, numberFormatStyle: .number.precision(.fractionLength(0)))) } ?? "—"
            return ("Énergie", "bolt", text, (summary.value ?? 0) > 0, CardTint.export)
        case "climate":
            return ("Climat", "thermometer.medium",
                    summary.value.map { $0.formatted(.number.precision(.fractionLength(1))) + "°" } ?? "—", false, CardTint.heat)
        case "batteries":
            return ("Piles", "battery.75", summary.active > 0 ? "\(summary.active) faible\(summary.active > 1 ? "s" : "")" : "OK",
                    summary.active > 0, CardTint.alert)
        default:
            return (control.kind.capitalized, "square", "\(count) appareil\(count > 1 ? "s" : "")", false, CardTint.device)
        }
    }
}

// MARK: - Raccourcis vers d'autres dashboards

struct DashboardShortcutsCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        let targets = widget.strings("dashboardIds").compactMap { id in model.visibleDashboards.first { $0.id == id } }
        Module(title: widget.displayTitle("Dashboards"), systemImage: "rectangle.on.rectangle") {
            LazyVGrid(columns: twoColumns, spacing: 6) {
                ForEach(targets) { dashboard in
                    ActionPill(title: dashboard.name, systemImage: "arrow.right.circle") {
                        model.selectedDashboardID = dashboard.id
                        return true
                    }
                }
            }
            .padding(.top, 4)
        }
    }
}
