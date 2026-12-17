import Foundation

// Modèles de la Web API locale Homey (API v3), limités aux champs utiles.
// Le décodage est volontairement tolérant : un champ absent ou inattendu ne doit pas faire échouer tout un dashboard.

// MARK: - Dashboards

public struct Dashboard: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let columns: [DashboardColumn]

    enum CodingKeys: String, CodingKey { case id, name, columns }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Dashboard"
        columns = try c.decodeIfPresent([DashboardColumn].self, forKey: .columns) ?? []
    }

    /// Tous les widgets, colonne par colonne, dans l'ordre d'affichage du mobile.
    public var widgets: [DashboardWidget] { columns.flatMap(\.widgets) }
}

public struct DashboardColumn: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let widgets: [DashboardWidget]

    enum CodingKeys: String, CodingKey { case id, widgets }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        widgets = try c.decodeIfPresent([DashboardWidget].self, forKey: .widgets) ?? []
    }
}

public struct DashboardWidget: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let type: String
    public let title: String?
    public let titleHidden: Bool
    public let data: WidgetData
    /// `data` brut, pour diagnostiquer les types de widgets encore inconnus.
    public let rawData: JSONValue?
    /// Le widget brut (diagnostic des types inconnus).
    public let raw: JSONValue?

    enum CodingKeys: String, CodingKey { case id, type, title, titleHidden, data }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "unknown"
        title = try c.decodeIfPresent(String.self, forKey: .title)
        titleHidden = try c.decodeIfPresent(Bool.self, forKey: .titleHidden) ?? false
        data = (try? c.decodeIfPresent(WidgetData.self, forKey: .data)) ?? WidgetData()
        rawData = try? c.decodeIfPresent(JSONValue.self, forKey: .data)
        raw = try? JSONValue(from: decoder)
    }

    public var kind: WidgetKind { WidgetKind(rawValue: type) ?? .unknown }
}

/// Types de widgets natifs de Homey, relevés sur un dashboard qui les contient tous (Homey 13, décembre 2026).
public enum WidgetKind: String, Sendable, CaseIterable {
    case thermostat
    case lightZones = "light_zones"
    case devicesZone = "devices_zone"
    case energyUsage = "energy_usage"
    case insightsChartLine = "insights_chart_line"
    case batteriesDeviceLow = "batteries_device_low"
    case appWebview = "app_webview"
    case devicesFavorites = "devices_favorites"
    case devicesCustom = "devices_custom"
    case flowsFavorites = "flows_favorites"
    case flowsCustom = "flows_custom"
    case moodsFavorites = "moods_favorites"
    case moodsZone = "moods_zone"
    case moodsCustom = "moods_custom"
    case speakerLarge = "device_speaker_large"
    case speakerSmall = "device_speaker_small"
    case lightDevice = "light_device"
    case lightGroup = "light_group"
    case logicVariables = "logic_variables"
    case energyDynamicPrices = "energy_dynamic_prices"
    case cameraLive = "device_camera_live"
    case batteriesDevices = "batteries_devices"
    case weather
    case weatherForecast = "weather_forecast"
    case sensorsSelection = "sensors_selection"
    case usersAvatars = "users_avatars"
    case notificationsSmall = "notifications_timeline_small"
    case notificationsLarge = "notifications_timeline_large"
    case webFrame = "web_frame"
    case note
    case zoneControls = "zone_controls"
    case dashboardsShortcuts = "dashboards_shortcuts"
    case unknown
}

public struct WidgetData: Decodable, Sendable, Hashable {
    public var deviceId: String?
    public var deviceIds: [String]?
    public var zoneId: String?
    public var subzones: Bool?
    public var logId: String?
    public var resolution: String?
    public var scale: String?
    public var appWidgetId: String?
    public var settings: JSONValue?

    public init() {}
}

// MARK: - Devices

public struct Device: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let zone: String?
    public let deviceClass: String?
    public let virtualClass: String?
    public let available: Bool
    public let ui: DeviceUI?
    public let uiIndicator: String?
    public private(set) var capabilitiesObj: [String: Capability]
    public let iconObj: IconRef?
    /// Images de l'appareil (pochette d'album d'une enceinte…).
    public let images: [DeviceImage]
    /// Flux vidéo de l'appareil (caméra, sonnette), servis en WebRTC par Homey.
    public let videos: [DeviceVideo]

    enum CodingKeys: String, CodingKey {
        case id, name, zone, virtualClass, available, ui, uiIndicator, capabilitiesObj, iconObj, images, videos
        case deviceClass = "class"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Appareil"
        zone = try c.decodeIfPresent(String.self, forKey: .zone)
        deviceClass = try c.decodeIfPresent(String.self, forKey: .deviceClass)
        virtualClass = try c.decodeIfPresent(String.self, forKey: .virtualClass)
        available = try c.decodeIfPresent(Bool.self, forKey: .available) ?? true
        ui = try? c.decodeIfPresent(DeviceUI.self, forKey: .ui)
        uiIndicator = try c.decodeIfPresent(String.self, forKey: .uiIndicator)
        capabilitiesObj = (try? c.decodeIfPresent([String: Capability].self, forKey: .capabilitiesObj)) ?? [:]
        iconObj = try? c.decodeIfPresent(IconRef.self, forKey: .iconObj)
        images = (try? c.decodeIfPresent([DeviceImage].self, forKey: .images)) ?? []
        videos = (try? c.decodeIfPresent([DeviceVideo].self, forKey: .videos)) ?? []
    }

    /// Vidéo de l'appareil choisie par un widget (« main » par défaut), sinon la première.
    public func video(_ id: String?) -> DeviceVideo? {
        videos.first { $0.id == (id ?? "main") } ?? videos.first
    }

    /// Classe affichée (une prise peut être déclarée « light » via virtualClass).
    public var effectiveClass: String? { virtualClass ?? deviceClass }

    public func capability(_ id: String) -> Capability? { capabilitiesObj[id] }

    /// Capability déclenchée par un clic sur la tuile, comme dans l'app mobile.
    public var quickAction: Capability? { ui?.quickAction.flatMap { capabilitiesObj[$0] } }

    /// Capability dont la valeur résume l'appareil, comme dans l'app mobile.
    public var indicator: Capability? { uiIndicator.flatMap { capabilitiesObj[$0] } }

    public var isOn: Bool? { capability("onoff")?.value?.boolValue }

    mutating func setCapabilities(_ capabilities: [String: Capability]) {
        capabilitiesObj = capabilities
    }
}

public struct DeviceUI: Decodable, Sendable, Hashable {
    public let quickAction: String?
}

/// Vidéo d'un appareil. `id` est propre à l'appareil (« main ») ; `videoObj.id` est l'identifiant à donner
/// aux routes de ManagerVideos (offre WebRTC, keep-alive).
public struct DeviceVideo: Decodable, Sendable, Hashable {
    public let id: String
    public let title: String?
    public let videoObj: VideoRef?

    public struct VideoRef: Decodable, Sendable, Hashable {
        public let id: String
        /// « webrtc », « rtsp », « hls »… : Homey sert tous les types en WebRTC depuis la 12.12.
        public let type: String?
        public let options: Options?
    }

    public struct Options: Decodable, Sendable, Hashable {
        /// L'offre doit-elle contenir un canal de données ? Certaines caméras l'exigent, d'autres le refusent.
        public let dataChannel: Bool?
    }

    /// Identifiant pour ManagerVideos.
    public var streamVideoId: String? { videoObj?.id }
    public var wantsDataChannel: Bool { videoObj?.options?.dataChannel ?? true }
}

public struct DeviceImage: Decodable, Sendable, Hashable {
    public let id: String
    public let imageObj: ImageRef?

    public struct ImageRef: Decodable, Sendable, Hashable {
        public let url: String?
        public let lastUpdated: Double?
    }
}

public struct IconRef: Decodable, Sendable, Hashable {
    public let id: String?
    public let url: String?
}

public struct Capability: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let type: String
    public private(set) var value: JSONValue?
    public let title: String?
    public let titleShort: String?
    public let titleTrue: String?
    public let titleFalse: String?
    public let units: String?
    public let decimals: Double?
    public let min: Double?
    public let max: Double?
    public let step: Double?
    public let setable: Bool
    public let lastUpdated: Double?

    enum CodingKeys: String, CodingKey {
        case id, type, value, title, titleShort, titleTrue, titleFalse, units, decimals, min, max, step, setable, lastUpdated
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "string"
        value = try c.decodeIfPresent(JSONValue.self, forKey: .value)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        titleShort = try c.decodeIfPresent(String.self, forKey: .titleShort)
        titleTrue = try c.decodeIfPresent(String.self, forKey: .titleTrue)
        titleFalse = try c.decodeIfPresent(String.self, forKey: .titleFalse)
        units = try c.decodeIfPresent(String.self, forKey: .units)
        decimals = try c.decodeIfPresent(Double.self, forKey: .decimals)
        min = try c.decodeIfPresent(Double.self, forKey: .min)
        max = try c.decodeIfPresent(Double.self, forKey: .max)
        step = try c.decodeIfPresent(Double.self, forKey: .step)
        setable = try c.decodeIfPresent(Bool.self, forKey: .setable) ?? false
        lastUpdated = try c.decodeIfPresent(Double.self, forKey: .lastUpdated)
    }

    public var isBooleanToggle: Bool { type == "boolean" && setable }

    func replacing(value newValue: JSONValue) -> Capability {
        var copy = self
        copy.value = newValue
        return copy
    }

    /// Valeur lisible : « 21,5 °C », « Allumé », « —  » si inconnue.
    public func formatted(locale: Locale = .current) -> String {
        guard let value, !value.isNull else { return "—" }
        switch value {
        case .bool(let on):
            return (on ? titleTrue : titleFalse) ?? (on ? "Oui" : "Non")
        case .number(let number):
            let digits = Int(decimals ?? 1)
            let text = number.formatted(.number.precision(.fractionLength(0...Swift.max(0, digits))).locale(locale))
            guard let units, !units.isEmpty else { return text }
            return "\(text) \(units)"
        case .string(let text):
            return text
        default:
            return "—"
        }
    }
}

// MARK: - Zones, utilisateur, flows, widgets d'apps

public struct Zone: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let parent: String?
}

public struct User: Decodable, Sendable, Hashable {
    public let id: String
    public let name: String?
    public let present: Bool?
    public let asleep: Bool?
    public let properties: UserProperties?
}

public struct UserProperties: Decodable, Sendable, Hashable {
    public let favoriteDevices: [String]?
    public let favoriteFlows: [String]?
    public let favoriteMoods: [String]?
}

public struct Flow: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String
    public let enabled: Bool?
    public let triggerable: Bool?
}

public struct AppWidget: Decodable, Sendable, Identifiable, Hashable {
    public let id: String
    public let name: String?
    public let ownerName: String?
    /// Hauteur déclarée : nombre (points) ou pourcentage de la largeur (« 50% »).
    public let height: JSONValue?
    public let transparent: Bool?
}

/// Référence d'un widget d'app : « homey:app:<appId>:<widgetId> ».
public struct AppWidgetRef: Sendable, Hashable {
    public let appId: String
    public let widgetId: String

    public init?(_ appWidgetId: String?) {
        guard let parts = appWidgetId?.split(separator: ":", omittingEmptySubsequences: false).map(String.init),
              parts.count == 4, parts[0] == "homey", parts[1] == "app", !parts[2].isEmpty, !parts[3].isEmpty
        else { return nil }
        appId = parts[2]
        widgetId = parts[3]
    }
}

/// Point d'une courbe Insights.
public struct InsightPoint: Sendable, Hashable {
    public let date: Date
    public let value: Double

    public init(date: Date, value: Double) {
        self.date = date
        self.value = value
    }

    /// Lit la réponse `entry` d'Insights : `{ values: [{ t, v }] }`, t en ISO 8601 ou en millisecondes.
    /// Le format n'est pas documenté : tout ce qui ne colle pas est ignoré.
    public static func parse(_ json: JSONValue) -> [InsightPoint] {
        let list: [JSONValue]
        switch json {
        case .object(let object): list = object["values"].flatMap { if case .array(let a) = $0 { a } else { nil } } ?? []
        case .array(let array): list = array
        default: list = []
        }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let isoPlain = ISO8601DateFormatter()
        return list.compactMap { entry in
            guard case .object(let point) = entry, let value = point["v"]?.doubleValue else { return nil }
            let date: Date?
            switch point["t"] {
            case .string(let text)?: date = iso.date(from: text) ?? isoPlain.date(from: text)
            case .number(let ms)?: date = Date(timeIntervalSince1970: ms / 1000)
            default: date = nil
            }
            return date.map { InsightPoint(date: $0, value: value) }
        }
    }
}
