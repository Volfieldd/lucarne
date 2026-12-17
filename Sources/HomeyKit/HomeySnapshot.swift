import Foundation

/// État de la Homey à un instant donné, et résolution des widgets de dashboard vers les appareils concernés.
/// Toute la logique « quel appareil pour quel widget » vit ici, pour être testable sans interface.
public struct HomeySnapshot: Sendable {
    public var dashboards: [Dashboard]
    public var devices: [String: Device]
    public var zones: [String: Zone]
    public var user: User?
    public var appWidgets: [String: AppWidget]

    public init(
        dashboards: [Dashboard] = [],
        devices: [String: Device] = [:],
        zones: [String: Zone] = [:],
        user: User? = nil,
        appWidgets: [String: AppWidget] = [:]
    ) {
        self.dashboards = dashboards
        self.devices = devices
        self.zones = zones
        self.user = user
        self.appWidgets = appWidgets
    }

    // MARK: Appareils

    public func device(_ id: String?) -> Device? { id.flatMap { devices[$0] } }

    /// Appareils favoris de l'utilisateur, dans l'ordre choisi dans l'app mobile.
    public var favoriteDevices: [Device] {
        (user?.properties?.favoriteDevices ?? []).compactMap { devices[$0] }
    }

    // MARK: Zones

    public func zoneName(_ id: String?) -> String? { id.flatMap { zones[$0]?.name } }

    /// La zone et, si demandé, toutes ses sous-zones (récursivement).
    public func zoneIds(_ root: String, includeSubzones: Bool) -> Set<String> {
        var result: Set<String> = [root]
        guard includeSubzones else { return result }
        var frontier = [root]
        while let current = frontier.popLast() {
            for zone in zones.values where zone.parent == current && !result.contains(zone.id) {
                result.insert(zone.id)
                frontier.append(zone.id)
            }
        }
        return result
    }

    /// Lumières pilotables (classe « light » et capability onoff) d'une zone.
    public func lights(inZone zoneId: String, includeSubzones: Bool) -> [Device] {
        let ids = zoneIds(zoneId, includeSubzones: includeSubzones)
        return devices.values
            .filter { device in
                guard let zone = device.zone, ids.contains(zone) else { return false }
                return device.effectiveClass == "light" && device.capability("onoff") != nil
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Appareils d'une zone (widget « appareils d'une zone »), triés par nom.
    public func devices(inZone zoneId: String, includeSubzones: Bool) -> [Device] {
        let ids = zoneIds(zoneId, includeSubzones: includeSubzones)
        return devices.values
            .filter { device in device.zone.map(ids.contains) ?? false }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Appareils d'un widget « appareils d'une zone » : sa zone, ou à défaut sa liste d'appareils.
    public func devices(for widget: DashboardWidget) -> [Device] {
        if let zone = widget.data.zoneId {
            let all = devices(inZone: zone, includeSubzones: widget.data.subzones ?? false)
            // deviceClasses : null = toutes les classes, sinon la liste retenue dans le widget.
            guard let classes = widget.rawData?.objectValue?["deviceClasses"]?.arrayValue?.compactMap(\.stringValue),
                  !classes.isEmpty else { return all }
            return all.filter { device in [device.deviceClass, device.virtualClass].contains { $0.map(classes.contains) ?? false } }
        }
        return (widget.data.deviceIds ?? []).compactMap { devices[$0] }
    }

    // MARK: Batteries

    /// Appareils dont la pile est faible : alarme batterie active ou niveau sous le seuil.
    public func lowBatteryDevices(threshold: Double = 20) -> [Device] {
        devices.values
            .filter { device in
                if device.capability("alarm_battery")?.value?.boolValue == true { return true }
                if let level = device.capability("measure_battery")?.value?.doubleValue { return level < threshold }
                return false
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: Insights

    /// Un logId de la forme « homey:device:<id>:<capability> » pointe vers une capability d'appareil.
    public func capability(forLogId logId: String?) -> (device: Device, capability: Capability)? {
        guard let parts = logId?.split(separator: ":", maxSplits: 3).map(String.init),
              parts.count == 4, parts[0] == "homey", parts[1] == "device",
              let device = devices[parts[2]], let capability = device.capability(parts[3])
        else { return nil }
        return (device, capability)
    }

    // MARK: Énergie

    /// Puissance instantanée d'un appareil (compteur, prise…), en priorité measure_power.
    public func power(of deviceId: String?) -> Capability? {
        guard let device = device(deviceId) else { return nil }
        return device.capability("measure_power") ?? device.capabilitiesObj.values.first { $0.id.hasPrefix("measure_power") }
    }

    // MARK: Temps réel

    /// Émetteurs à suivre pour un dashboard : ses appareils (« homey:device:<id> ») et les apps de ses widgets
    /// (« homey:app:<appId> »). Sans dashboard, les appareils favoris.
    public func realtimeURIs(for dashboard: Dashboard?) -> Set<String> {
        var deviceIds: Set<String> = []
        var appIds: Set<String> = []
        for widget in dashboard?.widgets ?? [] {
            switch widget.kind {
            case .thermostat, .energyUsage:
                if let id = widget.data.deviceId { deviceIds.insert(id) }
            case .insightsChartLine:
                if let found = capability(forLogId: widget.data.logId) { deviceIds.insert(found.device.id) }
            case .lightZones:
                if let zone = widget.data.zoneId {
                    deviceIds.formUnion(lights(inZone: zone, includeSubzones: widget.data.subzones ?? false).map(\.id))
                }
            case .devicesZone:
                deviceIds.formUnion(devices(for: widget).map(\.id))
            case .appWebview:
                if let ref = AppWidgetRef(widget.data.appWidgetId) { appIds.insert(ref.appId) }
            case .batteriesDeviceLow, .unknown:
                break
            }
        }
        if dashboard?.widgets.isEmpty ?? true {
            deviceIds.formUnion(favoriteDevices.map(\.id))
        }
        return Set(deviceIds.filter { devices[$0] != nil }.map { "homey:device:\($0)" })
            .union(appIds.map { "homey:app:\($0)" })
    }

    // MARK: Mise à jour locale (optimiste)

    /// Remplace la valeur d'une capability sans attendre Homey, pour une interface réactive.
    public mutating func apply(deviceId: String, capabilityId: String, value: JSONValue) {
        guard let device = devices[deviceId], let capability = device.capabilitiesObj[capabilityId] else { return }
        devices[deviceId] = device.replacing(capability.replacing(value: value))
    }
}

extension Device {
    func replacing(_ capability: Capability) -> Device {
        var copy = self
        var caps = capabilitiesObj
        caps[capability.id] = capability
        copy.setCapabilities(caps)
        return copy
    }
}
