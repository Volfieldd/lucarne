import Foundation

// Données dont dépendent les widgets autres que les appareils : ambiances, variables, flows, météo,
// notifications, personnes, prix de l'électricité, notes. Formats relevés sur Homey 13 (décembre 2026) ;
// la lecture est tolérante : un champ absent donne une valeur vide, jamais une erreur.

// MARK: - Champs des widgets

extension DashboardWidget {
    /// Champ texte de `data` (lightId, speakerId, url…).
    public func string(_ key: String) -> String? { rawData?.objectValue?[key]?.stringValue }

    /// Liste de textes de `data` (deviceIds, flowIds, controls…).
    public func strings(_ key: String) -> [String] {
        (rawData?.objectValue?[key]?.arrayValue ?? []).compactMap(\.stringValue)
    }

    public func bool(_ key: String) -> Bool? { rawData?.objectValue?[key]?.boolValue }
}

// MARK: - Modèles

public struct Mood: Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let zone: String?
    public let preset: String?
}

public struct LogicVariable: Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    /// boolean, number ou string.
    public let type: String
    public var value: JSONValue
}

public struct FlowItem: Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let enabled: Bool
    public let triggerable: Bool
    public let advanced: Bool
}

public struct WeatherInfo: Sendable, Hashable {
    public struct Forecast: Sendable, Hashable {
        public let time: Date
        public let iconId: String?
        public let temperature: Double?
        public let min: Double?
        public let max: Double?
    }

    public let city: String?
    public let state: String?
    public let temperature: Double?
    public let units: String
    public let iconId: String?
    public let humidity: Double?
    public let min: Double?
    public let max: Double?
    public let daily: [Forecast]
    public let hourly: [Forecast]
}

public struct HomeyNotice: Sendable, Identifiable, Hashable {
    public let id: String
    public let date: Date?
    public let excerpt: String
    public let ownerName: String?
}

public struct HomeyPerson: Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let avatar: URL?
    public let present: Bool
    public let asleep: Bool
}

public struct DynamicPrices: Sendable, Hashable {
    public struct Interval: Sendable, Hashable {
        public let start: Date
        public let end: Date
        public let value: Double
    }

    public let intervals: [Interval]
    /// « EUR »
    public let currency: String?
    /// « kWh »
    public let unit: String?
    public let lowest: Double?
    public let highest: Double?
    public let average: Double?

    public func current(at date: Date = Date()) -> Interval? {
        intervals.first { $0.start <= date && date < $0.end }
    }
}

/// Tout ce que les widgets du dashboard affiché demandent en plus des appareils.
public struct DashboardExtras: Sendable {
    public var moods: [String: Mood] = [:]
    public var variables: [String: LogicVariable] = [:]
    public var flows: [String: FlowItem] = [:]
    public var weather: WeatherInfo?
    /// Les plus récentes d'abord.
    public var notifications: [HomeyNotice] = []
    public var people: [HomeyPerson] = []
    public var prices: DynamicPrices?
    /// Texte des widgets « note », par identifiant de widget.
    public var notes: [String: String] = [:]

    public init() {}
}

/// Données à charger pour un dashboard.
public enum ExtraKind: Sendable, Hashable, CaseIterable {
    case moods, variables, flows, weather, notifications, people, prices, notes
}

extension Dashboard {
    public var extraNeeds: Set<ExtraKind> {
        var needs: Set<ExtraKind> = []
        for widget in widgets {
            switch widget.kind {
            case .moodsFavorites, .moodsZone, .moodsCustom: needs.insert(.moods)
            case .logicVariables: needs.insert(.variables)
            case .flowsFavorites, .flowsCustom: needs.insert(.flows)
            case .weather, .weatherForecast: needs.insert(.weather)
            case .notificationsSmall, .notificationsLarge: needs.insert(.notifications)
            case .usersAvatars: needs.insert(.people)
            case .energyDynamicPrices: needs.insert(.prices)
            case .note: needs.insert(.notes)
            default: break
            }
        }
        return needs
    }
}

// MARK: - Lecture des réponses

public enum ExtrasParser {
    public static func moods(_ json: JSONValue) -> [String: Mood] {
        var result: [String: Mood] = [:]
        for (key, value) in json.objectValue ?? [:] {
            guard let object = value.objectValue else { continue }
            let id = object["id"]?.stringValue ?? key
            result[id] = Mood(id: id, name: object["name"]?.stringValue ?? "Ambiance",
                              zone: object["zone"]?.stringValue, preset: object["preset"]?.stringValue)
        }
        return result
    }

    public static func variables(_ json: JSONValue) -> [String: LogicVariable] {
        var result: [String: LogicVariable] = [:]
        for (key, value) in json.objectValue ?? [:] {
            guard let object = value.objectValue else { continue }
            let id = object["id"]?.stringValue ?? key
            result[id] = LogicVariable(id: id, name: object["name"]?.stringValue ?? "Variable",
                                       type: object["type"]?.stringValue ?? "string", value: object["value"] ?? .null)
        }
        return result
    }

    public static func flows(_ json: JSONValue, advanced: Bool) -> [String: FlowItem] {
        var result: [String: FlowItem] = [:]
        for (key, value) in json.objectValue ?? [:] {
            guard let object = value.objectValue else { continue }
            let id = object["id"]?.stringValue ?? key
            result[id] = FlowItem(id: id, name: object["name"]?.stringValue ?? "Flow",
                                  enabled: object["enabled"]?.boolValue ?? true,
                                  triggerable: object["triggerable"]?.boolValue ?? false, advanced: advanced)
        }
        return result
    }

    public static func weather(_ json: JSONValue) -> WeatherInfo? {
        guard let object = json.objectValue else { return nil }
        func forecasts(_ key: String) -> [WeatherInfo.Forecast] {
            (object[key]?.arrayValue ?? []).compactMap { item in
                guard let f = item.objectValue, let time = f["time"]?.doubleValue else { return nil }
                return WeatherInfo.Forecast(
                    time: Date(timeIntervalSince1970: time > 1e11 ? time / 1000 : time),
                    iconId: f["iconId"]?.stringValue, temperature: f["temperature"]?.doubleValue,
                    min: f["temperatureMin"]?.doubleValue, max: f["temperatureMax"]?.doubleValue
                )
            }
        }
        return WeatherInfo(
            city: object["city"]?.stringValue, state: object["state"]?.stringValue,
            temperature: object["temperature"]?.doubleValue,
            units: object["temperatureUnits"]?.stringValue ?? "°C", iconId: object["iconId"]?.stringValue,
            humidity: object["humidity"]?.doubleValue,
            min: object["temperatureMin"]?.doubleValue, max: object["temperatureMax"]?.doubleValue,
            daily: forecasts("forecast"), hourly: forecasts("forecastHourly")
        )
    }

    public static func notifications(_ json: JSONValue) -> [HomeyNotice] {
        (json.objectValue ?? [:]).compactMap { key, value -> HomeyNotice? in
            guard let object = value.objectValue else { return nil }
            return HomeyNotice(id: object["id"]?.stringValue ?? key,
                               date: object["dateCreated"]?.stringValue.flatMap(HomeyDate.parse),
                               excerpt: object["excerpt"]?.stringValue ?? "",
                               ownerName: object["ownerName"]?.stringValue)
        }
        .sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
    }

    public static func people(_ json: JSONValue) -> [HomeyPerson] {
        (json.objectValue ?? [:]).compactMap { key, value -> HomeyPerson? in
            // Comptes sans nom (invitation non acceptée…) ou désactivés : ignorés, comme dans l'app mobile.
            guard let object = value.objectValue, object["enabled"]?.boolValue != false,
                  let name = object["name"]?.stringValue, !name.isEmpty else { return nil }
            return HomeyPerson(id: object["id"]?.stringValue ?? key, name: name,
                               avatar: object["avatar"]?.stringValue.flatMap(URL.init(string:)),
                               present: object["present"]?.boolValue ?? false,
                               asleep: object["asleep"]?.boolValue ?? false)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public static func prices(_ json: JSONValue) -> DynamicPrices? {
        guard let object = json.objectValue else { return nil }
        let intervals = (object["pricesPerInterval"]?.arrayValue ?? []).compactMap { item -> DynamicPrices.Interval? in
            guard let i = item.objectValue, let value = i["value"]?.doubleValue,
                  let start = i["periodStart"]?.stringValue.flatMap(HomeyDate.parse),
                  let end = i["periodEnd"]?.stringValue.flatMap(HomeyDate.parse) else { return nil }
            return .init(start: start, end: end, value: value)
        }
        guard !intervals.isEmpty else { return nil }
        return DynamicPrices(
            intervals: intervals.sorted { $0.start < $1.start },
            currency: object["priceUnit"]?.stringValue, unit: object["measureUnit"]?.stringValue,
            lowest: object["lowestPriceWithUserCosts"]?.doubleValue,
            highest: object["highestPriceWithUserCosts"]?.doubleValue,
            average: object["averagePriceWithUserCosts"]?.doubleValue
        )
    }

    /// Texte d'une note : le champ « text » de l'état du widget, sinon son premier texte.
    public static func note(_ json: JSONValue) -> String? {
        guard let object = json.objectValue else { return nil }
        if let text = object["text"]?.stringValue { return text }
        return object.keys.sorted().compactMap { object[$0]?.stringValue }.first
    }
}

/// Dates ISO 8601 de Homey, avec ou sans fractions de seconde.
public enum HomeyDate {
    public static func parse(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}

// MARK: - Appareils des widgets

extension HomeySnapshot {
    /// Appareils affichés par un widget (pour l'affichage et pour le temps réel).
    public func deviceIds(for widget: DashboardWidget) -> [String] {
        switch widget.kind {
        case .thermostat, .energyUsage, .cameraLive:
            return widget.data.deviceId.map { [$0] } ?? []
        case .insightsChartLine:
            return capability(forLogId: widget.data.logId).map { [$0.device.id] } ?? []
        case .lightZones:
            guard let zone = widget.data.zoneId else { return [] }
            return lights(inZone: zone, includeSubzones: widget.data.subzones ?? false).map(\.id)
        case .devicesZone:
            return devices(for: widget).map(\.id)
        case .devicesFavorites:
            return favoriteDevices.map(\.id)
        case .devicesCustom, .batteriesDevices:
            return widget.strings("deviceIds")
        case .lightDevice:
            return widget.string("lightId").map { [$0] } ?? []
        case .lightGroup:
            return widget.strings("lightIds")
        case .speakerLarge, .speakerSmall:
            return widget.string("speakerId").map { [$0] } ?? []
        case .sensorsSelection:
            return sensorReadings(for: widget).map(\.device.id)
        case .zoneControls:
            return Set(zoneControls(for: widget).map(\.zoneId))
                .flatMap { devices(inZone: $0, includeSubzones: true).map(\.id) }
        default:
            return []
        }
    }

    /// Capteurs choisis : « <deviceId>:<capabilityId> ».
    public func sensorReadings(for widget: DashboardWidget) -> [(device: Device, capability: Capability)] {
        widget.strings("capabilitiesIds").compactMap { entry in
            let parts = entry.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2, let device = devices[parts[0]], let capability = device.capability(parts[1]) else { return nil }
            return (device, capability)
        }
    }

    /// Contrôles de zone : « <zoneId>:<sorte> » (lights, activity, speakers, energy, climate, batteries).
    public func zoneControls(for widget: DashboardWidget) -> [ZoneControl] {
        widget.strings("controls").compactMap { entry in
            let parts = entry.split(separator: ":", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            return ZoneControl(id: entry, zoneId: parts[0], kind: parts[1])
        }
    }

    /// Résumé d'une zone pour un contrôle de zone.
    public func summary(of control: ZoneControl) -> ZoneSummary {
        let devices = devices(inZone: control.zoneId, includeSubzones: true)
        switch control.kind {
        case "lights":
            let lights = devices.filter { $0.effectiveClass == "light" && $0.capability("onoff") != nil }
            return ZoneSummary(devices: lights, active: lights.filter { $0.isOn == true }.count, value: nil)
        case "activity":
            let sensors = devices.filter { $0.capability("alarm_motion") != nil || $0.capability("alarm_contact") != nil }
            let active = sensors.filter {
                $0.capability("alarm_motion")?.value?.boolValue == true || $0.capability("alarm_contact")?.value?.boolValue == true
            }
            return ZoneSummary(devices: sensors, active: active.count, value: nil)
        case "speakers":
            let speakers = devices.filter { $0.capability("speaker_playing") != nil }
            return ZoneSummary(devices: speakers,
                               active: speakers.filter { $0.capability("speaker_playing")?.value?.boolValue == true }.count,
                               value: nil)
        case "energy":
            let meters = devices.filter { $0.capability("measure_power") != nil }
            let total = meters.compactMap { $0.capability("measure_power")?.value?.doubleValue }.reduce(0, +)
            return ZoneSummary(devices: meters, active: 0, value: meters.isEmpty ? nil : total)
        case "climate":
            let sensors = devices.filter { $0.capability("measure_temperature") != nil }
            let values = sensors.compactMap { $0.capability("measure_temperature")?.value?.doubleValue }
            return ZoneSummary(devices: sensors, active: 0,
                               value: values.isEmpty ? nil : values.reduce(0, +) / Double(values.count))
        case "batteries":
            let powered = devices.filter { $0.capability("measure_battery") != nil || $0.capability("alarm_battery") != nil }
            let low = powered.filter(\.batteryIsLow)
            return ZoneSummary(devices: powered, active: low.count, value: nil)
        default:
            return ZoneSummary(devices: devices, active: 0, value: nil)
        }
    }
}

public struct ZoneControl: Sendable, Identifiable, Hashable {
    public let id: String
    public let zoneId: String
    public let kind: String
}

public struct ZoneSummary: Sendable {
    public let devices: [Device]
    /// Lumières allumées, capteurs actifs, enceintes en lecture, piles faibles.
    public let active: Int
    /// Puissance totale (W) ou température moyenne.
    public let value: Double?
}

extension Device {
    /// Pile faible : alarme de l'appareil, ou 20 % et moins.
    public var batteryIsLow: Bool {
        if capability("alarm_battery")?.value?.boolValue == true { return true }
        if let level = capability("measure_battery")?.value?.doubleValue { return level <= 20 }
        return false
    }

    /// Adresse de la pochette d'album (enceinte) et sa date de mise à jour.
    public var albumArt: (path: String, version: Double)? {
        guard let image = images.first(where: { $0.id == "albumart" }) ?? images.first,
              let url = image.imageObj?.url else { return nil }
        return (url, image.imageObj?.lastUpdated ?? 0)
    }
}
