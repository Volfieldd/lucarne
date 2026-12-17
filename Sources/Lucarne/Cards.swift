import Charts
import HomeyKit
import SwiftUI

// MARK: - Style commun (façon Centre de contrôle)

/// Couleurs réservées à ce qui est actif : lampe allumée, chauffage, injection…
enum CardTint {
    static let heat = Color.orange
    static let light = Color(red: 0.98, green: 0.74, blue: 0.18)
    static let export = Color.green
    static let chart = Color.blue
    static let alert = Color.red
    static let device = Color.teal
}

/// Module : fond gris léger, sans ombre ni bordure ; petite étiquette grise, puis le contenu.
/// `plain` retire le fond (widgets d'apps, qui dessinent déjà leur propre carte).
struct Module<Content: View, Accessory: View>: View {
    var title: String
    var systemImage: String
    var iconTint: Color?
    var dimmed = false
    var plain = false
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(iconTint ?? .secondary)
                    .frame(width: 14)
                Text(title)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 2)
                accessory
            }
            content
        }
        .padding(.horizontal, plain ? 2 : 11)
        .padding(.vertical, plain ? 0 : 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            if !plain {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.055))
            }
        }
        .opacity(dimmed ? 0.5 : 1)
    }
}

extension Module where Accessory == EmptyView {
    init(title: String, systemImage: String, iconTint: Color? = nil, dimmed: Bool = false, plain: Bool = false,
         @ViewBuilder content: () -> Content) {
        self.init(title: title, systemImage: systemImage, iconTint: iconTint, dimmed: dimmed, plain: plain,
                  accessory: { EmptyView() }, content: content)
    }
}

/// Chiffre principal d'un module.
struct BigValue: View {
    var text: String
    var unit: String?
    var color: Color = .primary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(text)
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .contentTransition(.numericText())
            if let unit {
                Text(unit).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

struct Caption: View {
    var text: String
    var color: Color = .secondary
    var body: some View {
        Text(text).font(.system(size: 11)).foregroundStyle(color).lineLimit(1)
    }
}

// MARK: - Aiguillage

struct WidgetCard: View {
    let widget: DashboardWidget

    var body: some View {
        switch widget.kind {
        case .thermostat: ThermostatCard(widget: widget)
        case .lightZones: LightZoneCard(widget: widget)
        case .devicesZone: DevicesZoneCard(widget: widget)
        case .energyUsage: EnergyCard(widget: widget)
        case .insightsChartLine: InsightsCard(widget: widget)
        case .batteriesDeviceLow: EmptyView() // affiché en badge dans l'en-tête
        case .appWebview: AppWidgetCard(widget: widget)
        case .devicesFavorites, .devicesCustom: DeviceListWidgetCard(widget: widget)
        case .flowsFavorites, .flowsCustom: FlowsCard(widget: widget)
        case .moodsFavorites, .moodsZone, .moodsCustom: MoodsCard(widget: widget)
        case .speakerLarge, .speakerSmall: SpeakerCard(widget: widget)
        case .lightDevice: LightDeviceCard(widget: widget)
        case .lightGroup: LightGroupCard(widget: widget)
        case .logicVariables: LogicVariablesCard(widget: widget)
        case .energyDynamicPrices: DynamicPricesCard(widget: widget)
        case .cameraLive: CameraCard(widget: widget)
        case .batteriesDevices: BatteriesDevicesCard(widget: widget)
        case .weather: WeatherCard(widget: widget)
        case .weatherForecast: WeatherForecastCard(widget: widget)
        case .sensorsSelection: SensorsCard(widget: widget)
        case .usersAvatars: UsersAvatarsCard(widget: widget)
        case .notificationsSmall, .notificationsLarge: NotificationsCard(widget: widget)
        case .webFrame: WebFrameCard(widget: widget)
        case .note: NoteCard(widget: widget)
        case .zoneControls: ZoneControlsCard(widget: widget)
        case .dashboardsShortcuts: DashboardShortcutsCard(widget: widget)
        case .unknown:
            Module(title: widget.title ?? widget.type, systemImage: "questionmark.square.dashed", dimmed: true) {
                Caption(text: "Widget pas encore pris en charge")
            }
        }
    }
}

extension DashboardWidget {
    func displayTitle(_ fallback: String?) -> String {
        (titleHidden ? nil : title) ?? fallback ?? title ?? "Widget"
    }
}

// MARK: - Thermostat

struct ThermostatCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget
    @State private var hovering = false

    var body: some View {
        if let device = model.snapshot.device(widget.data.deviceId) {
            let measured = device.capability("measure_temperature")?.value?.doubleValue
            let target = device.capability("target_temperature")
            let targetValue = target?.value?.doubleValue
            let heating = (measured ?? .infinity) < (targetValue ?? -.infinity)
            Module(
                title: widget.displayTitle(device.name),
                systemImage: "thermometer.medium",
                iconTint: heating ? CardTint.heat : nil,
                dimmed: !device.available,
                accessory: {
                    if hovering, target?.setable == true, let presets, !presets.isEmpty {
                        Menu {
                            ForEach(presets, id: \.label) { preset in
                                Button("\(preset.label) — \(Self.degrees(preset.value))") {
                                    model.setTarget(device, to: preset.value)
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle").font(.system(size: 12))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Préréglages")
                    }
                }
            ) {
                BigValue(text: measured.map(Self.degrees) ?? "—")
                if let target, let targetValue {
                    if hovering, target.setable {
                        HStack(spacing: 6) {
                            StepButton(symbol: "minus") { model.adjustTarget(device, by: -(target.step ?? 0.5)) }
                            Text(Self.degrees(targetValue))
                                .font(.system(size: 12, weight: .medium))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .frame(minWidth: 34)
                            StepButton(symbol: "plus") { model.adjustTarget(device, by: target.step ?? 0.5) }
                        }
                    } else {
                        Caption(text: "Consigne \(Self.degrees(targetValue))" + (heating ? " · chauffe" : ""),
                                color: heating ? CardTint.heat : .secondary)
                    }
                }
            }
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
        } else {
            MissingDeviceCard(title: widget.displayTitle("Thermostat"))
        }
    }

    /// Préréglages du widget mobile (réglages comfort / eco / hot).
    private var presets: [(label: String, value: Double)]? {
        guard case .object(let settings)? = widget.data.settings else { return nil }
        let list = [("eco", "Éco"), ("comfort", "Confort"), ("hot", "Chaud")]
        return list.compactMap { key, label in settings[key]?.doubleValue.map { (label: label, value: $0) } }
    }

    static func degrees(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1))) + "°"
    }
}

struct StepButton: View {
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Lumières d'une zone

struct LightZoneCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    private let grid = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    var body: some View {
        let zoneId = widget.data.zoneId ?? ""
        let lights = model.snapshot.lights(inZone: zoneId, includeSubzones: widget.data.subzones ?? false)
        let onCount = lights.filter { $0.isOn == true }.count
        let title = widget.displayTitle(model.snapshot.zoneName(zoneId) ?? "Lumières")
        Module(
            title: lights.isEmpty ? title : "\(title) · \(onCount) sur \(lights.count)",
            systemImage: "lightbulb",
            iconTint: onCount > 0 ? CardTint.light : nil,
            accessory: {
                if !lights.isEmpty {
                    Button(onCount > 0 ? "Tout éteindre" : "Tout allumer") { model.toggleLights(lights) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.accentColor)
                }
            }
        ) {
            if lights.isEmpty {
                Caption(text: "Aucune lumière dans cette zone")
            } else {
                LazyVGrid(columns: grid, spacing: 6) {
                    ForEach(lights) { LightPill(light: $0) }
                }
                .padding(.top, 4)
            }
        }
    }
}

/// Pastille de lampe : un clic allume ou éteint.
struct LightPill: View {
    @Environment(AppModel.self) private var model
    let light: Device
    @State private var hovering = false

    var body: some View {
        let isOn = light.isOn == true
        Button {
            model.toggleLight(light)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isOn ? "lightbulb.fill" : "lightbulb")
                    .font(.system(size: 11))
                    .foregroundStyle(isOn ? CardTint.light : .secondary)
                Text(light.name)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isOn ? CardTint.light.opacity(0.22) : Color.primary.opacity(hovering ? 0.08 : 0.05))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .opacity(light.available ? 1 : 0.5)
        .help(dimText(isOn) ?? light.name)
    }

    private func dimText(_ isOn: Bool) -> String? {
        guard isOn, let dim = light.capability("dim")?.value?.doubleValue else { return nil }
        return "\(light.name) — \(dim.formatted(.percent.precision(.fractionLength(0))))"
    }
}

// MARK: - Appareils d'une zone

struct DevicesZoneCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        let zoneName = widget.data.zoneId.flatMap { model.snapshot.zoneName($0) }
        DeviceGridCard(title: widget.displayTitle(zoneName ?? "Appareils"), devices: model.snapshot.devices(for: widget))
    }
}

extension Device {
    /// Action rapide booléenne (onoff…) active.
    var quickActionIsOn: Bool {
        guard let action = quickAction, action.isBooleanToggle else { return false }
        return action.value?.boolValue == true
    }
}

/// Pastille d'appareil : icône, nom, valeur principale ; un clic bascule l'action rapide (onoff…) quand il y en a une.
struct DevicePill: View {
    @Environment(AppModel.self) private var model
    let device: Device
    @State private var hovering = false

    var body: some View {
        let toggle = device.quickAction.flatMap { $0.isBooleanToggle ? $0 : nil }
        let isOn = device.quickActionIsOn
        let content = HStack(spacing: 6) {
            Image(systemName: DeviceIcon.symbol(for: device.effectiveClass))
                .symbolVariant(isOn ? .fill : .none)
                .font(.system(size: 11))
                .foregroundStyle(isOn ? CardTint.device : .secondary)
                .frame(width: 14)
            Text(device.name)
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 2)
            if let indicator = device.indicator, indicator.id != toggle?.id {
                Text(indicator.formatted())
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isOn ? CardTint.device.opacity(0.18)
                      : Color.primary.opacity(hovering && toggle != nil ? 0.08 : 0.05))
        )
        .contentShape(Rectangle())

        Group {
            if let toggle {
                Button { model.toggle(device, capability: toggle) } label: { content }
                    .buttonStyle(.plain)
                    .onHover { hovering = $0 }
            } else {
                content
            }
        }
        .opacity(device.available ? 1 : 0.5)
        .help(device.name)
    }
}

// MARK: - Énergie

struct EnergyCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        let watts = model.snapshot.power(of: widget.data.deviceId)?.value?.doubleValue
        let exporting = (watts ?? 0) < 0
        Module(title: widget.displayTitle("Énergie"), systemImage: "bolt", iconTint: exporting ? CardTint.export : nil) {
            BigValue(text: watts.map(PowerFormatter.compact(watts:)) ?? "—", color: exporting ? CardTint.export : .primary)
            Caption(text: watts == nil ? "—" : exporting ? "Injection" : "Consommation")
        }
        .help(model.snapshot.device(widget.data.deviceId)?.name ?? "")
    }
}

// MARK: - Courbe Insights

struct InsightsCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget

    var body: some View {
        let resolved = model.snapshot.capability(forLogId: widget.data.logId)
        let points = widget.data.logId.flatMap { model.insights[$0] } ?? []
        let title = widget.displayTitle(resolved?.capability.title ?? "Insights")
        Module(
            title: "\(title) · \(Self.resolutionLabel(widget.data.resolution))",
            systemImage: "chart.xyaxis.line",
            dimmed: resolved == nil
        ) {
            let parts = Self.split(resolved?.capability.formatted() ?? "—")
            BigValue(text: parts.value, unit: parts.unit)
            if points.count > 1 {
                Chart(points, id: \.date) { point in
                    LineMark(x: .value("Heure", point.date), y: .value("Valeur", point.value))
                        .foregroundStyle(CardTint.chart)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                        .interpolationMethod(.monotone)
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 20)
                .help(Self.range(points))
            } else if let device = resolved?.device {
                Caption(text: device.name)
            }
        }
    }

    /// « 556 ppm » → (« 556 », « ppm ») pour afficher l'unité en petit.
    static func split(_ text: String) -> (value: String, unit: String?) {
        guard let space = text.lastIndex(where: { $0 == " " || $0 == "\u{00A0}" || $0 == "\u{202F}" }),
              text[text.index(after: space)...].contains(where: \.isLetter)
        else { return (text, nil) }
        return (String(text[..<space]), String(text[text.index(after: space)...]))
    }

    static func range(_ points: [InsightPoint]) -> String {
        let values = points.map(\.value)
        guard let low = values.min(), let high = values.max() else { return "" }
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
        return "min \(low.formatted(format)) · max \(high.formatted(format))"
    }

    static func resolutionLabel(_ resolution: String?) -> String {
        switch resolution {
        case "lastHour": "1 h"
        case "last6Hours": "6 h"
        case "last24Hours", nil: "24 h"
        case "last7Days": "7 j"
        case "last14Days": "14 j"
        case "last31Days": "31 j"
        default: resolution ?? ""
        }
    }
}

// MARK: - Piles faibles (badge de l'en-tête)

struct BatteryBadge: View {
    @Environment(AppModel.self) private var model
    @State private var showing = false

    var body: some View {
        let low = model.snapshot.lowBatteryDevices()
        if !low.isEmpty {
            Button {
                showing.toggle()
            } label: {
                Label(low.count == 1 ? "1 pile faible" : "\(low.count) piles faibles", systemImage: "battery.25")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(CardTint.alert)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(CardTint.alert.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(low) { device in
                        HStack {
                            Text(device.name).lineLimit(1)
                            Spacer(minLength: 16)
                            Text(device.capability("measure_battery")?.formatted() ?? "Faible")
                                .monospacedDigit()
                                .foregroundStyle(CardTint.alert)
                        }
                        .font(.callout)
                    }
                }
                .padding(12)
                .frame(minWidth: 200)
            }
        }
    }
}

// MARK: - Widget d'app (page web)

struct AppWidgetCard: View {
    @Environment(AppModel.self) private var model
    let widget: DashboardWidget
    @State private var requestedHeight: JSONValue?
    @State private var width: CGFloat = 356

    var body: some View {
        let appWidget = widget.data.appWidgetId.flatMap { model.snapshot.appWidgets[$0] }
        Module(title: widget.displayTitle(appWidget?.name), systemImage: "square.on.square", plain: true) {
            if let ref = AppWidgetRef(widget.data.appWidgetId),
               let pageURL = model.appWidgetPageURL(ref, instanceId: widget.id),
               let homeyURL = model.homeyURL {
                WidgetWebView(
                    instanceId: widget.id,
                    pageURL: pageURL,
                    homeyURL: homeyURL,
                    handle: { event, data in
                        try await model.handleWidgetMessage(event, data: data, widget: widget, ref: ref)
                    },
                    onHeight: { requestedHeight = $0 },
                    subscribe: { event, deliver in model.addAppListener(appId: ref.appId, event: event, deliver: deliver) },
                    unsubscribe: { model.removeAppListeners($0) }
                )
                .frame(height: height(declared: appWidget?.height))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .background(GeometryReader { proxy in
                    Color.clear.onAppear { width = proxy.size.width }
                })
            } else {
                Caption(text: "Widget introuvable")
            }
        }
    }

    /// Hauteur déjà demandée par la page gardée en mémoire (retour sur le dashboard).
    private var cachedHeight: JSONValue? {
        guard let pageURL = AppWidgetRef(widget.data.appWidgetId).flatMap({ model.appWidgetPageURL($0, instanceId: widget.id) })
        else { return nil }
        return WidgetWebViewCache.shared.coordinator(for: WidgetWebViewCache.key(instanceId: widget.id, pageURL: pageURL))?.lastHeight
    }

    /// Hauteur en points : celle demandée par le widget, sinon celle déclarée par l'app. « 50% » = moitié de la largeur.
    private func height(declared: JSONValue?) -> CGFloat {
        let value = requestedHeight.flatMap { $0.isNull ? nil : $0 } ?? cachedHeight ?? declared
        switch value {
        case .number(let points)?: return min(max(points, 40), 600)
        case .string(let text)? where text.hasSuffix("%"):
            let ratio = Double(text.dropLast()) ?? 50
            return min(max(width * ratio / 100, 40), 600)
        case .string(let text)?: return min(max(Double(text) ?? 140, 40), 600)
        default: return 140
        }
    }
}

// MARK: - Divers

struct MissingDeviceCard: View {
    let title: String
    var body: some View {
        Module(title: title, systemImage: "exclamationmark.triangle", dimmed: true) {
            Caption(text: "Appareil introuvable")
        }
    }
}

/// Favoris (repli quand il n'y a pas de dashboard).
struct FavoritesCard: View {
    let devices: [Device]

    var body: some View {
        Module(title: "Favoris", systemImage: "star") {
            VStack(spacing: 2) {
                ForEach(devices) { DeviceRow(device: $0) }
            }
            .padding(.top, 2)
        }
    }
}

struct DeviceRow: View {
    @Environment(AppModel.self) private var model
    let device: Device

    var body: some View {
        let toggle = device.quickAction.flatMap { $0.isBooleanToggle ? $0 : nil }
        let isOn = toggle?.value?.boolValue == true
        HStack(spacing: 8) {
            Image(systemName: DeviceIcon.symbol(for: device.effectiveClass))
                .symbolVariant(isOn ? .fill : .none)
                .font(.system(size: 12))
                .foregroundStyle(isOn ? CardTint.device : .secondary)
                .frame(width: 16)
            Text(device.name).font(.system(size: 12.5)).lineLimit(1)
            Spacer()
            if let indicator = device.indicator {
                Caption(text: indicator.formatted())
            }
            if let toggle {
                Toggle("", isOn: Binding(get: { isOn }, set: { _ in model.toggle(device, capability: toggle) }))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
            }
        }
        .padding(.vertical, 3)
        .opacity(device.available ? 1 : 0.5)
    }
}

enum DeviceIcon {
    static func symbol(for deviceClass: String?) -> String {
        switch deviceClass {
        case "light": "lightbulb"
        case "socket": "powerplug"
        case "thermostat", "heater": "thermometer.medium"
        case "sensor": "sensor"
        case "speaker", "amplifier": "hifispeaker"
        case "tv": "tv"
        case "windowcoverings", "curtain", "blinds", "sunshade": "blinds.horizontal.closed"
        case "lock": "lock"
        case "fan": "fan"
        case "camera": "video"
        case "doorbell": "bell"
        case "garagedoor": "door.garage.closed"
        case "vacuumcleaner": "fan.floor"
        case "homealarm": "shield"
        default: "square.grid.2x2"
        }
    }
}
