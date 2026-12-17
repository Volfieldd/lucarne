import Foundation

/// Homey de démonstration, entièrement dans l'app : une maison fictive avec deux dashboards.
/// Sert à essayer Lucarne sans Homey, et à la revue de l'App Store (le testeur d'Apple n'a pas de Homey).
/// Les requêtes vers `DemoHomey.baseURL` sont servies par un URLProtocol ; les actions (allumer, régler,
/// lancer un flow…) modifient l'état en mémoire, comme le ferait une vraie Homey.
public enum DemoHomey {
    public static let baseURL = URL(string: "http://demo.lucarne.invalid")!
    public static let token = "demo"

    /// Session à donner à `HomeyClient` pour parler à la maison de démonstration.
    public static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DemoURLProtocol.self]
        return URLSession(configuration: configuration)
    }()

    public static func client() -> HomeyClient {
        HomeyClient(baseURL: baseURL, token: token, session: session)
    }

    public static func isDemo(_ url: URL?) -> Bool { url?.host() == baseURL.host() }

    /// Remet la maison dans son état de départ.
    public static func reset() { DemoState.shared.reset() }
}

// MARK: - Serveur en mémoire

final class DemoURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { DemoHomey.isDemo(request.url) }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let body = request.httpBody ?? request.httpBodyStream.map(Self.read)
        let (status, payload) = DemoState.shared.handle(method: request.httpMethod ?? "GET", url: url, body: body)
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

final class DemoState: @unchecked Sendable {
    static let shared = DemoState()

    private let lock = NSLock()
    private var devices: [String: [String: Any]] = [:]
    private var variables: [String: [String: Any]] = [:]

    private init() { reset() }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        devices = DemoData.devices()
        variables = DemoData.variables
    }

    func handle(method: String, url: URL, body: Data?) -> (Int, Any) {
        lock.lock()
        defer { lock.unlock() }
        let path = url.path()
        let parts = path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        let json = body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]

        switch (method, path) {
        case ("GET", "/api/manager/system/ping"): return (200, [:])
        case ("GET", "/api/manager/devices/device"): return (200, devices)
        case ("GET", "/api/manager/dashboards/dashboard"): return (200, DemoData.dashboards)
        case ("GET", "/api/manager/dashboards/appwidget"): return (200, [:])
        case ("GET", "/api/manager/zones/zone"): return (200, DemoData.zones)
        case ("GET", "/api/manager/users/user/me"): return (200, DemoData.me)
        case ("GET", "/api/manager/users/user"): return (200, DemoData.users)
        case ("GET", "/api/manager/moods/mood"): return (200, DemoData.moods)
        case ("GET", "/api/manager/flow/flow"): return (200, DemoData.flows)
        case ("GET", "/api/manager/flow/advancedflow"): return (200, [:])
        case ("GET", "/api/manager/logic/variable"): return (200, variables)
        case ("GET", "/api/manager/weather/weather"): return (200, DemoData.weather())
        case ("GET", "/api/manager/notifications/notification"): return (200, DemoData.notifications())
        case ("GET", "/api/manager/energy/price/electricity/dynamic"): return (200, DemoData.prices())
        default: break
        }

        // /api/manager/devices/device/<id>/capability/<capability>
        if method == "PUT", parts.count == 7, parts[2] == "devices", parts[5] == "capability" {
            let id = parts[4], capability = parts[6]
            guard var device = devices[id], var caps = device["capabilitiesObj"] as? [String: [String: Any]],
                  var cap = caps[capability] else { return (404, ["error": "Not found"]) }
            cap["value"] = json?["value"] ?? NSNull()
            caps[capability] = cap
            // Une lampe réglée à 0 % s'éteint, une lampe réglée s'allume, comme sur une vraie Homey.
            if capability == "dim", var onoff = caps["onoff"] {
                onoff["value"] = ((json?["value"] as? Double) ?? 0) > 0
                caps["onoff"] = onoff
            }
            device["capabilitiesObj"] = caps
            devices[id] = device
            return (200, [:])
        }
        // /api/manager/logic/variable/<id>
        if method == "PUT", parts.count == 5, parts[2] == "logic", var variable = variables[parts[4]] {
            variable["value"] = json?["value"] ?? NSNull()
            variables[parts[4]] = variable
            return (200, [:])
        }
        // Flows et ambiances : accepté, rien à simuler.
        if method == "POST", path.hasSuffix("/trigger") || path.hasSuffix("/set") { return (200, [:]) }
        // /api/manager/insights/log/<uri>/<id>/entry
        if method == "GET", parts.count == 7, parts[2] == "insights", parts[6] == "entry" {
            return (200, DemoData.insights(capability: parts[5]))
        }
        // /api/manager/dashboards/widgetstore/<id>/state
        if method == "GET", parts.count == 6, parts[2] == "dashboards", parts[3] == "widgetstore" {
            return (200, DemoData.notes[parts[4]].map { ["text": $0] } ?? [:])
        }
        return (404, ["error": "Not found"])
    }
}

// MARK: - La maison fictive

enum DemoData {
    static var zones: [String: Any] { [
        "home": ["id": "home", "name": "Maison", "parent": NSNull()],
        "living": ["id": "living", "name": "Salon", "parent": "home"],
        "kitchen": ["id": "kitchen", "name": "Cuisine", "parent": "home"],
        "bedroom": ["id": "bedroom", "name": "Chambre", "parent": "home"],
        "garden": ["id": "garden", "name": "Jardin", "parent": "home"],
    ] }

    private static func cap(_ id: String, _ type: String, _ value: Any, title: String, units: String? = nil,
                            setable: Bool = false, extra: [String: Any] = [:]) -> [String: Any] {
        var result: [String: Any] = ["id": id, "type": type, "value": value, "title": title, "setable": setable, "getable": true,
                                     "decimals": type == "number" ? 1 : NSNull()]
        if let units { result["units"] = units }
        return result.merging(extra) { $1 }
    }

    private static func device(_ id: String, _ name: String, zone: String, cls: String, indicator: String? = nil,
                               quickAction: String? = nil, caps: [[String: Any]]) -> [String: Any] {
        [
            "id": id, "name": name, "zone": zone, "class": cls, "available": true, "ready": true,
            "ui": ["quickAction": quickAction as Any? ?? NSNull()], "uiIndicator": indicator as Any? ?? NSNull(),
            "capabilitiesObj": Dictionary(uniqueKeysWithValues: caps.map { ($0["id"] as! String, $0) }),
        ]
    }

    private static func onoff(_ on: Bool) -> [String: Any] { cap("onoff", "boolean", on, title: "Allumé", setable: true) }
    private static func dim(_ level: Double) -> [String: Any] {
        cap("dim", "number", level, title: "Luminosité", units: "%", setable: true, extra: ["min": 0, "max": 1, "step": 0.01])
    }
    private static func temperature(_ value: Double) -> [String: Any] {
        cap("measure_temperature", "number", value, title: "Température", units: "°C")
    }
    private static func battery(_ value: Double) -> [String: Any] {
        cap("measure_battery", "number", value, title: "Batterie", units: "%", extra: ["decimals": 0])
    }

    static func devices() -> [String: [String: Any]] {
        let list: [[String: Any]] = [
            device("living-lamp", "Lampadaire", zone: "living", cls: "light", quickAction: "onoff", caps: [onoff(true), dim(0.7)]),
            device("living-spots", "Spots", zone: "living", cls: "light", quickAction: "onoff", caps: [onoff(false), dim(0.4)]),
            device("kitchen-light", "Plafonnier", zone: "kitchen", cls: "light", quickAction: "onoff", caps: [onoff(true)]),
            device("bedroom-lamp", "Lampe de chevet", zone: "bedroom", cls: "light", quickAction: "onoff", caps: [onoff(false), dim(0.3)]),
            device("garden-light", "Guirlande", zone: "garden", cls: "socket", quickAction: "onoff", caps: [onoff(false)]),
            device("living-thermostat", "Thermostat salon", zone: "living", cls: "thermostat", indicator: "measure_temperature", caps: [
                temperature(20.6),
                cap("target_temperature", "number", 21, title: "Consigne", units: "°C", setable: true,
                    extra: ["min": 5, "max": 30, "step": 0.5]),
                cap("measure_humidity", "number", 48, title: "Humidité", units: "%", extra: ["decimals": 0]),
            ]),
            device("bedroom-thermostat", "Radiateur chambre", zone: "bedroom", cls: "thermostat", indicator: "measure_temperature", caps: [
                temperature(18.4),
                cap("target_temperature", "number", 18.5, title: "Consigne", units: "°C", setable: true,
                    extra: ["min": 5, "max": 30, "step": 0.5]),
                battery(64),
            ]),
            device("meter", "Compteur", zone: "home", cls: "sensor", indicator: "measure_power", caps: [
                cap("measure_power", "number", 1240, title: "Puissance", units: "W", extra: ["decimals": 0]),
                cap("meter_power", "number", 5321.4, title: "Énergie", units: "kWh"),
            ]),
            device("garden-sensor", "Station météo", zone: "garden", cls: "sensor", indicator: "measure_temperature", caps: [
                temperature(7.2), cap("measure_luminance", "number", 860, title: "Luminosité", units: "lx", extra: ["decimals": 0]),
                battery(11),
            ]),
            device("door-sensor", "Porte d'entrée", zone: "living", cls: "sensor", indicator: "alarm_contact", caps: [
                cap("alarm_contact", "boolean", false, title: "Ouverte", extra: ["titleTrue": "Ouverte", "titleFalse": "Fermée"]),
                battery(82),
            ]),
            device("motion-kitchen", "Mouvement cuisine", zone: "kitchen", cls: "sensor", indicator: "alarm_motion", caps: [
                cap("alarm_motion", "boolean", true, title: "Mouvement"), battery(57),
            ]),
            device("speaker", "Enceinte salon", zone: "living", cls: "speaker", caps: [
                cap("speaker_playing", "boolean", true, title: "Lecture", setable: true),
                cap("speaker_track", "string", "Clair de lune", title: "Titre"),
                cap("speaker_artist", "string", "Claude Debussy", title: "Artiste"),
                cap("speaker_next", "boolean", false, title: "Suivant", setable: true),
                cap("speaker_prev", "boolean", false, title: "Précédent", setable: true),
                cap("volume_set", "number", 0.35, title: "Volume", setable: true, extra: ["min": 0, "max": 1]),
            ]),
        ]
        return Dictionary(uniqueKeysWithValues: list.map { ($0["id"] as! String, $0) })
    }

    private static func widget(_ id: String, _ type: String, title: String? = nil, _ data: [String: Any] = [:]) -> [String: Any] {
        ["id": id, "type": type, "title": title as Any? ?? NSNull(), "titleHidden": false, "titleModified": title != nil, "data": data]
    }

    static var dashboards: [String: Any] { [
        "demo-home": [
            "id": "demo-home", "name": "Maison", "columns": [[
                "id": "home-col", "widgets": [
                    widget("w-weather", "weather"),
                    widget("w-thermostat", "thermostat", title: "Salon", ["deviceId": "living-thermostat"]),
                    widget("w-energy", "energy_usage", title: "Consommation", ["deviceId": "meter"]),
                    widget("w-lamp", "light_device", ["lightId": "living-lamp"]),
                    widget("w-controls", "zone_controls", title: "Maison", ["controls": ["home:lights", "home:climate", "home:energy", "home:batteries"]]),
                    widget("w-favorites", "devices_favorites"),
                    widget("w-moods", "moods_favorites"),
                    widget("w-flows", "flows_favorites"),
                    widget("w-speaker", "device_speaker_small", ["speakerId": "speaker"]),
                    widget("w-note", "note", ["color": "yellow"]),
                    widget("w-notifications", "notifications_timeline_small"),
                ],
            ]],
        ],
        "demo-energy": [
            "id": "demo-energy", "name": "Énergie et chauffage", "columns": [[
                "id": "energy-col", "widgets": [
                    widget("w-prices", "energy_dynamic_prices"),
                    widget("w-power-chart", "insights_chart_line", title: "Puissance",
                           ["logId": "homey:device:meter:measure_power", "resolution": "last24Hours"]),
                    widget("w-bedroom", "thermostat", title: "Chambre", ["deviceId": "bedroom-thermostat"]),
                    widget("w-forecast", "weather_forecast"),
                    widget("w-sensors", "sensors_selection",
                           ["capabilitiesIds": ["garden-sensor:measure_temperature", "garden-sensor:measure_luminance",
                                                "living-thermostat:measure_humidity"]]),
                    widget("w-batteries", "batteries_devices",
                           ["deviceIds": ["garden-sensor", "door-sensor", "motion-kitchen", "bedroom-thermostat"]]),
                    widget("w-variables", "logic_variables", ["variableIds": ["v-holiday", "v-eco", "v-guests"]]),
                    widget("w-people", "users_avatars"),
                ],
            ]],
        ],
    ] }

    static var me: [String: Any] { [
        "id": "demo-user", "name": "Camille", "present": true, "asleep": false,
        "properties": [
            "favoriteDevices": ["kitchen-light", "living-spots", "garden-light", "door-sensor"],
            "favoriteMoods": ["mood-evening", "mood-cinema"],
            "favoriteFlows": ["flow-leave", "flow-night"],
        ],
    ] }

    static var users: [String: Any] { [
        "demo-user": ["id": "demo-user", "name": "Camille", "present": true, "asleep": false, "enabled": true],
        "demo-user-2": ["id": "demo-user-2", "name": "Alex", "present": false, "asleep": false, "enabled": true],
        "demo-user-3": ["id": "demo-user-3", "name": "Léa", "present": true, "asleep": true, "enabled": true],
    ] }

    static var moods: [String: Any] { [
        "mood-evening": ["id": "mood-evening", "name": "Soirée", "zone": "living"],
        "mood-cinema": ["id": "mood-cinema", "name": "Cinéma", "zone": "living"],
    ] }

    static var flows: [String: Any] { [
        "flow-leave": ["id": "flow-leave", "name": "Je pars", "enabled": true, "triggerable": true],
        "flow-night": ["id": "flow-night", "name": "Bonne nuit", "enabled": true, "triggerable": true],
    ] }

    static var variables: [String: [String: Any]] { [
        "v-holiday": ["id": "v-holiday", "name": "Vacances", "type": "boolean", "value": false],
        "v-eco": ["id": "v-eco", "name": "Consigne éco", "type": "number", "value": 17.5],
        "v-guests": ["id": "v-guests", "name": "Invités", "type": "boolean", "value": true],
    ] }

    static let notes: [String: String] = [
        "w-note": "Mode démo : une maison fictive, sans Homey. Les boutons fonctionnent mais rien n'est piloté.",
    ]

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    static func weather() -> [String: Any] {
        let start = Calendar.current.startOfDay(for: Date())
        let icons = ["clouds_day", "rain_day", "clear_day", "clouds_heavy_day", "clear_day", "drizzle_day"]
        let forecast = icons.enumerated().map { index, icon -> [String: Any] in
            let day = start.addingTimeInterval(Double(index) * 86_400 + 12 * 3600)
            return ["time": day.timeIntervalSince1970, "iconId": icon, "temperature": 9 + index % 3,
                    "temperatureMin": 3 + index % 2, "temperatureMax": 10 + index % 4]
        }
        return ["city": "Lucarne-sur-Mer", "state": "Éclaircies", "temperature": 8.4, "temperatureUnits": "°C",
                "iconId": "clouds_day", "humidity": 0.71, "temperatureMin": 3.2, "temperatureMax": 10.1, "forecast": forecast]
    }

    static func notifications() -> [String: Any] {
        let now = Date()
        let items: [(String, String, TimeInterval)] = [
            ("Présence", "**Alex** a quitté la maison.", 25 * 60),
            ("Énergie", "La pile de la **Station météo** est faible (11 %).", 3 * 3600),
            ("Flow", "Bonne nuit : toutes les lumières sont éteintes.", 14 * 3600),
        ]
        return Dictionary(uniqueKeysWithValues: items.enumerated().map { index, item in
            ("n\(index)", ["id": "n\(index)", "ownerName": item.0, "excerpt": item.1, "dateCreated": iso(now.addingTimeInterval(-item.2))])
        })
    }

    /// Prix par quart d'heure sur la journée : bas la nuit, pics le matin et le soir.
    static func prices() -> [String: Any] {
        let start = Calendar.current.startOfDay(for: Date())
        let values = (0..<96).map { index -> Double in
            let hour = Double(index) / 4
            let peak = exp(-pow(hour - 8, 2) / 3) * 0.07 + exp(-pow(hour - 19, 2) / 4) * 0.09
            return ((0.12 + peak + 0.01 * sin(hour)) * 1000).rounded() / 1000
        }
        let intervals = values.enumerated().map { index, value -> [String: Any] in
            ["periodStart": iso(start.addingTimeInterval(Double(index) * 900)),
             "periodEnd": iso(start.addingTimeInterval(Double(index + 1) * 900)), "value": value]
        }
        return ["priceUnit": "EUR", "measureUnit": "kWh", "pricesPerInterval": intervals,
                "lowestPriceWithUserCosts": values.min()!, "highestPriceWithUserCosts": values.max()!]
    }

    /// Courbe des dernières 24 heures, une valeur par demi-heure.
    static func insights(capability: String) -> [String: Any] {
        let now = Date()
        let values = (0..<48).map { index -> [String: Any] in
            let t = now.addingTimeInterval(-Double(47 - index) * 1800)
            let hour = Double(Calendar.current.component(.hour, from: t))
            let base = capability == "measure_power" ? 450 + 900 * exp(-pow(hour - 19, 2) / 6) + 500 * exp(-pow(hour - 8, 2) / 2) : 20
            return ["t": iso(t), "v": (base + 40 * sin(Double(index) / 2.3)).rounded()]
        }
        return ["values": values]
    }
}
