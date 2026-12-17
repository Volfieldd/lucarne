import Foundation
import Testing
@testable import HomeyKit

private func fixture<T: Decodable>(_ name: String, as type: T.Type = T.self) throws -> T {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
}

private func snapshot() throws -> HomeySnapshot {
    HomeySnapshot(
        dashboards: Array(try fixture("dashboards", as: [String: Dashboard].self).values),
        devices: try fixture("devices"),
        zones: try fixture("zones"),
        user: try fixture("me")
    )
}

@Suite("Décodage")
struct DecodingTests {
    @Test func dashboardWidgetsAndKinds() throws {
        let dashboard = try #require(try snapshot().dashboards.first)
        #expect(dashboard.name == "Maison")
        #expect(dashboard.widgets.map(\.kind) == [
            .thermostat, .lightZones, .energyUsage, .insightsChartLine, .batteriesDeviceLow, .appWebview, .unknown,
        ])
        let thermostat = dashboard.widgets[0]
        #expect(thermostat.data.deviceId == "thermo")
        #expect(thermostat.data.settings == .object(["comfort": .number(21), "eco": .number(18), "hot": .number(23)]))
        #expect(dashboard.widgets[1].data.subzones == true)
        #expect(dashboard.widgets[3].data.logId == "homey:device:co2:measure_co2")
    }

    @Test func toleratesBrokenDevice() throws {
        let devices = try snapshot().devices
        let broken = try #require(devices["broken"])
        #expect(broken.capabilitiesObj.isEmpty)
        #expect(broken.ui == nil)
        #expect(broken.available)
    }

    @Test func quickActionAndIndicator() throws {
        let devices = try snapshot().devices
        #expect(devices["lamp-living"]?.quickAction?.id == "onoff")
        #expect(devices["lamp-living"]?.isOn == true)
        #expect(devices["thermo"]?.quickAction == nil)
        #expect(devices["thermo"]?.indicator?.id == "measure_temperature")
        #expect(devices["plug-kitchen"]?.effectiveClass == "light")
    }

    @Test func formatting() throws {
        let devices = try snapshot().devices
        let fr = Locale(identifier: "fr_FR")
        #expect(devices["thermo"]?.capability("measure_temperature")?.formatted(locale: fr) == "20,5 °C")
        // Le français groupe les milliers avec une espace fine insécable.
        let power = devices["meter"]?.capability("measure_power")?.formatted(locale: fr)
        #expect(power?.replacingOccurrences(of: "\u{202F}", with: " ") == "2 346 W")
        #expect(devices["co2"]?.capability("alarm_battery")?.formatted(locale: fr) == "Pile faible")
        #expect(devices["lamp-garage"]?.capability("onoff")?.formatted(locale: fr) == "—")
    }
}

@Suite("Résolution des widgets")
struct ResolutionTests {
    @Test func lightsInZoneWithSubzones() throws {
        let snap = try snapshot()
        #expect(snap.lights(inZone: "home", includeSubzones: true).map(\.id) == ["plug-kitchen", "lamp-living"])
        #expect(snap.lights(inZone: "home", includeSubzones: false).isEmpty)
        #expect(snap.lights(inZone: "living", includeSubzones: false).map(\.id) == ["lamp-living"])
    }

    @Test func lowBatteries() throws {
        #expect(try snapshot().lowBatteryDevices().map(\.id) == ["co2", "thermo"])
    }

    @Test func logIdResolution() throws {
        let snap = try snapshot()
        let resolved = try #require(snap.capability(forLogId: "homey:device:co2:measure_co2"))
        #expect(resolved.device.id == "co2")
        #expect(resolved.capability.formatted(locale: Locale(identifier: "fr_FR")) == "812 ppm")
        #expect(snap.capability(forLogId: "homey:manager:weather:temperature") == nil)
        #expect(snap.capability(forLogId: nil) == nil)
    }

    @Test func favoritesSkipUnknownIds() throws {
        #expect(try snapshot().favoriteDevices.map(\.id) == ["lamp-living", "meter"])
    }

    @Test func powerAndOptimisticUpdate() throws {
        var snap = try snapshot()
        #expect(snap.power(of: "meter")?.value == .number(2345.6))
        snap.apply(deviceId: "lamp-living", capabilityId: "onoff", value: .bool(false))
        #expect(snap.devices["lamp-living"]?.isOn == false)
        snap.apply(deviceId: "inconnu", capabilityId: "onoff", value: .bool(true))
        #expect(snap.devices["inconnu"] == nil)
    }

    @Test func urlNormalization() {
        #expect(HomeyClient.normalizedURL(from: "10.0.0.2:4859/")?.absoluteString == "http://10.0.0.2:4859")
        #expect(HomeyClient.normalizedURL(from: " https://homey.local ")?.absoluteString == "https://homey.local")
        #expect(HomeyClient.normalizedURL(from: "") == nil)
    }
}

/// Décode les réponses réelles enregistrées par scripts/probe-homey.sh, si elles existent (jamais committées).
@Suite("Réponses réelles (probe-output)")
struct RecordedResponseTests {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("probe-output")

    static var available: Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent("dashboards.json").path)
    }

    private func load<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(contentsOf: Self.directory.appendingPathComponent("\(name).json")))
    }

    @Test(.enabled(if: RecordedResponseTests.available))
    func decodesEverything() throws {
        let dashboards = try load("dashboards", as: [String: Dashboard].self)
        let devices = try load("devices", as: [String: Device].self)
        let me = try load("me", as: User.self)
        _ = try load("flows", as: [String: Flow].self)
        _ = try load("advflows", as: [String: Flow].self)
        _ = try load("appwidgets", as: [String: AppWidget].self)
        #expect(!dashboards.isEmpty)
        #expect(!devices.isEmpty)

        let snap = HomeySnapshot(dashboards: Array(dashboards.values), devices: devices, user: me)
        // Chaque widget qui référence un appareil doit le retrouver.
        for widget in snap.dashboards.flatMap(\.widgets) {
            if let id = widget.data.deviceId { #expect(snap.device(id) != nil, "appareil introuvable pour \(widget.type)") }
            if widget.kind == .insightsChartLine { #expect(snap.capability(forLogId: widget.data.logId) != nil) }
        }
        // Des favoris peuvent viser des appareils supprimés depuis : ils sont ignorés.
        #expect(snap.favoriteDevices.count <= (me.properties?.favoriteDevices?.count ?? 0))
    }
}

@Suite("Découverte mDNS")
struct DiscoveryTests {
    @Test func parsesTXTRecord() throws {
        let homey = try #require(DiscoveredHomey(
            serviceName: "Maison", txt: ["id": "abc123", "name": "Avrillé", "model": "shs", "version": "13.6.0"],
            host: "10.0.0.2", port: 4859
        ))
        #expect(homey.id == "abc123")
        #expect(homey.name == "Avrillé")
        #expect(homey.modelDescription == "Homey Self-Hosted Server")
        #expect(homey.url.absoluteString == "http://10.0.0.2:4859")
    }

    @Test func fallsBackToServiceNameAndHandlesIPv6() throws {
        let homey = try #require(DiscoveredHomey(serviceName: "Homey-42", txt: [:], host: "fe80::1%en0", port: 80))
        #expect(homey.id == "Homey-42")
        #expect(homey.name == "Homey-42")
        #expect(homey.modelDescription == "Homey")
        #expect(homey.url.absoluteString == "http://[fe80::1]:80")
        #expect(DiscoveredHomey(serviceName: "x", txt: [:], host: "", port: 80) == nil)
        #expect(DiscoveredHomey(serviceName: "x", txt: [:], host: "10.0.0.1", port: 0) == nil)
    }

    /// Recherche réelle sur le réseau local, à lancer à la main : LUCARNE_LIVE_DISCOVERY=1 swift test
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LUCARNE_LIVE_DISCOVERY"] == "1"))
    func findsAHomeyOnTheNetwork() async throws {
        let discovery = HomeyDiscovery()
        let found = await withTaskGroup(of: [DiscoveredHomey].self) { group in
            group.addTask {
                for await list in discovery.results() where !list.isEmpty { return list }
                return []
            }
            group.addTask { try? await Task.sleep(for: .seconds(8)); return [] }
            let first = await group.next() ?? []
            group.cancelAll()
            return first
        }
        #expect(!found.isEmpty)
        for homey in found { print("Trouvée : \(homey.name) — \(homey.modelDescription) — \(homey.url)") }
    }
}

@Suite("Widgets d'apps et Insights")
struct AppWidgetTests {
    @Test func appWidgetRef() throws {
        let ref = try #require(AppWidgetRef("homey:app:io.github.example.csnet:heating"))
        #expect(ref.appId == "io.github.example.csnet")
        #expect(ref.widgetId == "heating")
        #expect(AppWidgetRef("homey:app:onlyapp") == nil)
        #expect(AppWidgetRef("homey:device:x:y") == nil)
        #expect(AppWidgetRef(nil) == nil)
    }

    @Test func widgetURLs() throws {
        let client = HomeyClient(baseURL: URL(string: "http://10.0.0.2:4859")!, token: "t")
        let ref = try #require(AppWidgetRef("homey:app:com.example:heating"))
        #expect(client.appWidgetPageURL(ref, instanceId: "w-1")?.absoluteString
            == "http://10.0.0.2:4859/app/com.example/widgets/heating/index.html?widgetInstanceId=w-1")
    }

    @Test func insightsParsing() {
        let json: JSONValue = .object(["values": .array([
            .object(["t": .string("2026-12-16T10:00:00.000Z"), "v": .number(12.5)]),
            .object(["t": .number(1_765_880_400_000), "v": .number(13)]),
            .object(["t": .string("pas une date"), "v": .number(1)]),
            .object(["t": .string("2026-12-16T11:00:00Z"), "v": .null]),
        ])])
        let points = InsightPoint.parse(json)
        #expect(points.map(\.value) == [12.5, 13])
        #expect(InsightPoint.parse(.string("x")).isEmpty)
    }
}

@Suite("Mise en page")
struct LayoutTests {
    private func widget(_ id: String, _ type: String) throws -> DashboardWidget {
        let json = #"{"id":"\#(id)","type":"\#(type)","data":{}}"#
        return try JSONDecoder().decode(DashboardWidget.self, from: Data(json.utf8))
    }

    @Test func compactWidgetsArePaired() throws {
        let widgets = try [
            widget("t", "thermostat"), widget("e", "energy_usage"),
            widget("l", "light_zones"),
            widget("i", "insights_chart_line"), widget("b", "batteries_device_low"),
            widget("a", "app_webview"),
        ]
        let rows = WidgetRow.rows(widgets).map(\.id)
        // Paire, liste pleine largeur, compact seul (son voisin est une liste), piles retirées.
        #expect(rows == ["t+e", "l", "i", "a"])
    }
}

@Suite("Socket.IO")
struct SocketIOTests {
    @Test func decodesNamespacedEvent() throws {
        let packet = try #require(SocketIOPacket.decode(#"2/realtime/abc,["homey:device:d1","capability",{"capabilityId":"onoff","value":true}]"#))
        #expect(packet.kind == .event)
        #expect(packet.namespace == "/realtime/abc")
        #expect(packet.ackId == nil)
        let items = try #require(packet.payload?.arrayValue)
        #expect(items[0].stringValue == "homey:device:d1")
        #expect(items[2].objectValue?["value"]?.boolValue == true)
    }

    @Test func decodesAcksAndConnects() throws {
        let ack = try #require(SocketIOPacket.decode(#"312[null,{"namespace":"/ns"}]"#))
        #expect(ack.kind == .ack)
        #expect(ack.namespace == "/")
        #expect(ack.ackId == 12)
        #expect(ack.payload?.arrayValue?[1].objectValue?["namespace"]?.stringValue == "/ns")

        #expect(SocketIOPacket.decode("0") == SocketIOPacket(kind: .connect))
        #expect(SocketIOPacket.decode("0/ns") == SocketIOPacket(kind: .connect, namespace: "/ns"))
        #expect(SocketIOPacket.decode("0/ns,") == SocketIOPacket(kind: .connect, namespace: "/ns"))
        #expect(SocketIOPacket.decode("3/ns,4[]")?.ackId == 4)
        #expect(SocketIOPacket.decode("x") == nil)
        #expect(SocketIOPacket.decode("2[oops") == nil)
    }

    @Test func encodes() {
        #expect(SocketIOPacket(kind: .event, ackId: 1, payload: .array(["handshakeClient", .object(["token": "t"])])).encoded()
            == #"21["handshakeClient",{"token":"t"}]"#)
        #expect(SocketIOPacket(kind: .event, namespace: "/ns", ackId: 7, payload: .array(["subscribe", "homey:device:x"])).encoded()
            == #"2/ns,7["subscribe","homey:device:x"]"#)
        #expect(SocketIOPacket(kind: .connect, namespace: "/ns").encoded() == "0/ns")
    }
}

@Suite("Abonnements temps réel")
struct RealtimeURITests {
    @Test func urisCoverDashboardDevicesAndApps() throws {
        let snapshot = try snapshot()
        let dashboard = try #require(snapshot.dashboards.first)
        let uris = snapshot.realtimeURIs(for: dashboard)
        #expect(uris.contains("homey:device:thermo"))
        #expect(uris.contains("homey:device:co2"))
        #expect(uris.contains { $0.hasPrefix("homey:app:") })
        #expect(uris.allSatisfy { $0.hasPrefix("homey:device:") || $0.hasPrefix("homey:app:") })
        // Les appareils suivis existent tous.
        for uri in uris where uri.hasPrefix("homey:device:") {
            #expect(snapshot.device(String(uri.dropFirst("homey:device:".count))) != nil)
        }
    }
}

@Suite("Appareils d'une zone")
struct DevicesZoneTests {
    private func device(_ id: String, _ name: String, zone: String, cls: String) throws -> Device {
        let json = #"{"id": ""# + id + #"", "name": ""# + name + #"", "zone": ""# + zone + #"", "class": ""# + cls + #"", "capabilitiesObj": {}}"#
        return try JSONDecoder().decode(Device.self, from: Data(json.utf8))
    }

    private func widget(classes: String) throws -> DashboardWidget {
        let json = #"{"id": "w", "type": "devices_zone", "data": {"zoneId": "bureau", "hideHiddenDevices": true, "deviceClasses": "# + classes + "}}"
        return try JSONDecoder().decode(DashboardWidget.self, from: Data(json.utf8))
    }

    @Test func listsTheZoneDevicesSortedAndFiltered() throws {
        let snapshot = HomeySnapshot(devices: [
            "a": try device("a", "Lampe 10", zone: "bureau", cls: "light"),
            "b": try device("b", "Lampe 2", zone: "bureau", cls: "light"),
            "c": try device("c", "Prise PC", zone: "bureau", cls: "socket"),
            "d": try device("d", "Salon", zone: "salon", cls: "light"),
        ])
        let all = try widget(classes: "null")
        #expect(all.kind == .devicesZone)
        #expect(snapshot.devices(for: all).map(\.id) == ["b", "a", "c"])
        #expect(snapshot.devices(for: try widget(classes: #"["socket"]"#)).map(\.id) == ["c"])
        let dashboard = try JSONDecoder().decode(Dashboard.self, from: Data(#"{"id": "d", "name": "D", "columns": [{"id": "c", "widgets": [{"id": "w", "type": "devices_zone", "data": {"zoneId": "bureau"}}]}]}"#.utf8))
        let uris = snapshot.realtimeURIs(for: dashboard)
        #expect(uris.contains("homey:device:c") && !uris.contains("homey:device:d"))
    }
}

@Suite("Widgets du dashboard complet")
struct AllWidgetsTests {
    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    private func widget(_ type: String, _ data: String) throws -> DashboardWidget {
        let text = #"{"id": "w", "type": ""# + type + #"", "data": "# + data + "}"
        return try JSONDecoder().decode(DashboardWidget.self, from: Data(text.utf8))
    }

    @Test func everyObservedTypeIsKnown() throws {
        let types = ["devices_favorites", "devices_custom", "flows_favorites", "flows_custom", "moods_favorites", "moods_zone",
                     "moods_custom", "device_speaker_large", "device_speaker_small", "light_device", "light_group",
                     "logic_variables", "energy_dynamic_prices", "device_camera_live", "batteries_devices", "weather",
                     "weather_forecast", "sensors_selection", "users_avatars", "notifications_timeline_small",
                     "notifications_timeline_large", "web_frame", "note", "zone_controls", "dashboards_shortcuts"]
        for type in types { #expect(try widget(type, "{}").kind != .unknown, "\(type)") }
        #expect(try widget("light_device", #"{"lightId": "l1"}"#).string("lightId") == "l1")
        #expect(try widget("light_group", #"{"lightIds": ["a", "b"]}"#).strings("lightIds") == ["a", "b"])
    }

    @Test func parsesMoodsVariablesAndFlows() throws {
        let moods = ExtrasParser.moods(try json(#"{"m1": {"id": "m1", "name": "Concentration", "preset": "focus", "zone": "z"}}"#))
        #expect(moods["m1"]?.name == "Concentration" && moods["m1"]?.zone == "z")
        let variables = ExtrasParser.variables(try json(#"{"v": {"id": "v", "name": "Vacances", "type": "boolean", "value": true}}"#))
        #expect(variables["v"]?.value == .bool(true))
        let flows = ExtrasParser.flows(try json(#"{"f": {"id": "f", "name": "Bonne nuit", "enabled": true, "triggerable": true}}"#), advanced: true)
        #expect(flows["f"]?.advanced == true && flows["f"]?.triggerable == true)
    }

    @Test func parsesWeatherAndPrices() throws {
        let weather = try #require(ExtrasParser.weather(try json(#"""
            {"city": "Avrillé", "state": "Couvert", "temperature": 9, "temperatureUnits": "°C", "iconId": "clouds_heavy_night",
             "temperatureMin": 6.4, "temperatureMax": 9.2,
             "forecast": [{"iconId": "clouds_heavy_day", "temperature": 9.08, "temperatureMax": 11, "temperatureMin": 5.7, "time": 1797505200}]}
            """#)))
        #expect(weather.city == "Avrillé" && weather.daily.count == 1)
        #expect(weather.daily[0].time == Date(timeIntervalSince1970: 1797505200))
        let prices = try #require(ExtrasParser.prices(try json(#"""
            {"priceUnit": "EUR", "measureUnit": "kWh", "lowestPriceWithUserCosts": 0.11, "highestPriceWithUserCosts": 0.22,
             "pricesPerInterval": [{"periodStart": "2026-12-16T23:15:00.000Z", "periodEnd": "2026-12-16T23:30:00.000Z", "value": 0.2},
                                   {"periodStart": "2026-12-16T23:00:00.000Z", "periodEnd": "2026-12-16T23:15:00.000Z", "value": 0.12}]}
            """#)))
        #expect(prices.intervals.map(\.value) == [0.12, 0.2])
        #expect(prices.current(at: HomeyDate.parse("2026-12-16T23:20:00Z")!)?.value == 0.2)
    }

    @Test func notificationsNewestFirstAndNoteText() throws {
        let items = ExtrasParser.notifications(try json(#"""
            {"a": {"id": "a", "dateCreated": "2026-12-04T15:33:23.481Z", "excerpt": "ancien", "ownerName": "Présence"},
             "b": {"id": "b", "dateCreated": "2026-12-05T08:00:00.000Z", "excerpt": "récent"}}
            """#))
        #expect(items.map(\.id) == ["b", "a"])
        #expect(ExtrasParser.note(try json(#"{"text": "Courses"}"#)) == "Courses")
        #expect(ExtrasParser.note(try json("{}")) == nil)
    }

    @Test func zoneControlsAndSensors() throws {
        func device(_ id: String, cls: String, caps: String) throws -> Device {
            let text = #"{"id": ""# + id + #"", "name": ""# + id + #"", "zone": "z", "class": ""# + cls + #"", "capabilitiesObj": {"# + caps + "}}"
            return try JSONDecoder().decode(Device.self, from: Data(text.utf8))
        }
        let snapshot = HomeySnapshot(devices: [
            "l1": try device("l1", cls: "light", caps: #""onoff": {"id": "onoff", "type": "boolean", "value": true, "setable": true}"#),
            "l2": try device("l2", cls: "light", caps: #""onoff": {"id": "onoff", "type": "boolean", "value": false, "setable": true}"#),
            "t": try device("t", cls: "sensor", caps: #""measure_temperature": {"id": "measure_temperature", "type": "number", "value": 21}, "measure_luminance": {"id": "measure_luminance", "type": "number", "value": 120}, "measure_battery": {"id": "measure_battery", "type": "number", "value": 15}"#),
        ])
        let controls = try widget("zone_controls", #"{"controls": ["z:lights", "z:climate", "z:batteries"]}"#)
        let summaries = snapshot.zoneControls(for: controls).map { snapshot.summary(of: $0) }
        #expect(summaries[0].active == 1 && summaries[0].devices.count == 2)
        #expect(summaries[1].value == 21)
        #expect(summaries[2].active == 1)
        let sensors = try widget("sensors_selection", #"{"capabilitiesIds": ["t:measure_luminance", "absent:measure_luminance"]}"#)
        #expect(snapshot.sensorReadings(for: sensors).map(\.capability.id) == ["measure_luminance"])
        let dashboard = try JSONDecoder().decode(Dashboard.self, from: Data(#"{"id": "d", "name": "D", "columns": [{"id": "c", "widgets": [{"id": "w", "type": "zone_controls", "data": {"controls": ["z:lights"]}}, {"id": "n", "type": "note", "data": {}}, {"id": "m", "type": "weather", "data": {}}]}]}"#.utf8))
        #expect(snapshot.realtimeURIs(for: dashboard).contains("homey:device:l1"))
        #expect(dashboard.extraNeeds == [.notes, .weather])
    }
}

@Suite("Maison de démonstration")
struct DemoHomeyTests {
    @Test func servesDashboardsAndKeepsActions() async throws {
        DemoHomey.reset()
        let client = DemoHomey.client()
        let dashboards = try await client.dashboards()
        #expect(dashboards.count == 2)
        #expect(dashboards.flatMap(\.widgets).allSatisfy { $0.kind != .unknown })
        let devices = try await client.devices()
        let snapshot = HomeySnapshot(dashboards: dashboards, devices: devices, zones: try await client.zones(), user: try await client.me())
        #expect(snapshot.favoriteDevices.count == 4)
        try await client.setCapability(deviceId: "living-spots", capabilityId: "onoff", value: .bool(true))
        #expect(try await client.devices()["living-spots"]?.isOn == true)
        #expect(ExtrasParser.prices(try await client.getJSON("/api/manager/energy/price/electricity/dynamic?date=2026-12-17"))?.intervals.count == 96)
        #expect(ExtrasParser.weather(try await client.getJSON("/api/manager/weather/weather"))?.daily.count == 6)
        DemoHomey.reset()
    }
}

@Suite("Vidéo")
struct VideoTests {
    /// Forme relevée sur Homey 13.6 (sonnette Nest), identifiants remplacés.
    @Test func deviceVideos() throws {
        let device = try JSONDecoder().decode(Device.self, from: Data(#"""
        {"id": "d", "name": "Sonnette", "class": "doorbell", "videos": [{"id": "main", "title": "Live", "type": "camera",
         "videoObj": {"id": "v-uuid", "type": "webrtc", "options": {"dataChannel": false}, "ownerUri": "homey:app:com.google.nest"}}]}
        """#.utf8))
        let video = try #require(device.video("main"))
        #expect(video.streamVideoId == "v-uuid")
        #expect(video.wantsDataChannel == false)
        #expect(device.video("autre")?.id == "main") // repli sur la première
        #expect(device.video(nil)?.id == "main")

        let plain = try JSONDecoder().decode(Device.self, from: Data(#"{"id": "p", "name": "Prise"}"#.utf8))
        #expect(plain.videos.isEmpty)
        #expect(plain.video("main") == nil)
    }

    @Test func videoAnswer() throws {
        let answer = try #require(VideoAnswer(.object(["answerSdp": .string("v=0\r\n"), "streamId": .string("LMS_x")])))
        #expect(answer.sdp == "v=0\r\n")
        #expect(answer.streamId == "LMS_x")
        #expect(VideoAnswer(.string("v=0\r\no=-"))?.streamId == nil)
        #expect(VideoAnswer(.object(["streamId": .string("x")])) == nil)
        #expect(VideoAnswer(.string("erreur")) == nil)
    }
}
