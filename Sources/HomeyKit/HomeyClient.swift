import Foundation

public enum HomeyError: Error, LocalizedError, Sendable {
    case http(status: Int, body: String)
    case invalidResponse
    case decoding(path: String, message: String)

    public var errorDescription: String? {
        switch self {
        case .http(401, _), .http(403, _):
            return "Clé API refusée ou droits insuffisants (HTTP 401/403)."
        case .http(let status, let body):
            return "Homey a répondu HTTP \(status). \(body.prefix(200))"
        case .invalidResponse:
            return "Réponse inattendue de Homey."
        case .decoding(let path, let message):
            return "Réponse illisible pour \(path) : \(message)"
        }
    }
}

/// Réponse à une offre WebRTC : `{ answerSdp, streamId }` (relevé sur Homey 13, caméra Nest).
public struct VideoAnswer: Sendable, Hashable {
    public let sdp: String
    /// Présent quand la caméra accepte le keep-alive.
    public let streamId: String?

    public init?(_ value: JSONValue) {
        if let sdp = value.stringValue, sdp.hasPrefix("v=") {
            self.sdp = sdp
            streamId = nil
            return
        }
        guard let object = value.objectValue,
              let sdp = object["answerSdp"]?.stringValue ?? object["sdp"]?.stringValue else { return nil }
        self.sdp = sdp
        streamId = object["streamId"]?.stringValue
    }
}

/// Client minimal de la Web API locale Homey, authentifié par clé API (`Authorization: Bearer`).
/// Fonctionne avec Homey Pro (2023), Pro mini et Homey Self-Hosted Server.
public struct HomeyClient: Sendable {
    public let baseURL: URL
    private let token: String
    private let session: URLSession

    public init(baseURL: URL, token: String, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.token = token
        self.session = session
    }

    /// Accepte « 10.0.0.2 », « homey.local:4859 » ou une URL complète.
    public static func normalizedURL(from text: String) -> URL? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains("://") { trimmed = "http://" + trimmed }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let url = URL(string: trimmed), url.host != nil else { return nil }
        return url
    }

    // MARK: Lecture

    public func dashboards() async throws -> [Dashboard] {
        let map: [String: Dashboard] = try await get("/api/manager/dashboards/dashboard")
        return map.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func devices() async throws -> [String: Device] {
        try await get("/api/manager/devices/device")
    }

    public func zones() async throws -> [String: Zone] {
        try await get("/api/manager/zones/zone")
    }

    public func me() async throws -> User {
        try await get("/api/manager/users/user/me")
    }

    public func flows() async throws -> [String: Flow] {
        try await get("/api/manager/flow/flow")
    }

    public func advancedFlows() async throws -> [String: Flow] {
        try await get("/api/manager/flow/advancedflow")
    }

    public func appWidgets() async throws -> [String: AppWidget] {
        try await get("/api/manager/dashboards/appwidget")
    }

    // MARK: Actions

    public func setCapability(deviceId: String, capabilityId: String, value: JSONValue) async throws {
        _ = try await send(
            "PUT",
            "/api/manager/devices/device/\(escape(deviceId))/capability/\(escape(capabilityId))",
            body: ["value": value]
        )
    }

    public func triggerFlow(id: String, advanced: Bool) async throws {
        let manager = advanced ? "advancedflow" : "flow"
        _ = try await send("POST", "/api/manager/flow/\(manager)/\(escape(id))/trigger", body: [:])
    }

    /// Active une ambiance (mood).
    public func setMood(id: String) async throws {
        _ = try await send("POST", "/api/manager/moods/mood/\(escape(id))/set", body: [:])
    }

    /// Change la valeur d'une variable Logique.
    public func setVariable(id: String, value: JSONValue) async throws {
        _ = try await send("PUT", "/api/manager/logic/variable/\(escape(id))", body: ["value": value])
    }

    /// Octets d'une ressource de la Homey (image d'appareil : « /api/image/<id> »), avec la clé.
    public func data(path: String) async throws -> Data {
        try await send("GET", path, body: nil)
    }

    /// Identifiant de la Homey (en-tête X-Homey-ID de /api/manager/system/ping, sans authentification).
    public func homeyId() async -> String? {
        guard let url = URL(string: baseURL.absoluteString + "/api/manager/system/ping") else { return nil }
        let request = URLRequest(url: url, timeoutInterval: 5)
        guard let (_, response) = try? await session.data(for: request) else { return nil }
        return (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "X-Homey-ID")
    }

    /// Flux temps réel avec la même adresse et la même clé.
    public func realtime(homeyId: String?) -> HomeyRealtime {
        HomeyRealtime(baseURL: baseURL, token: token, homeyId: homeyId)
    }

    // MARK: Widgets d'apps

    /// URL de la page HTML d'un widget d'app (servie par Homey, sans authentification).
    public func appWidgetPageURL(_ ref: AppWidgetRef, instanceId: String) -> URL? {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        components?.path = "/app/\(ref.appId)/widgets/\(ref.widgetId)/index.html"
        components?.queryItems = [URLQueryItem(name: "widgetInstanceId", value: instanceId)]
        return components?.url
    }

    /// Relaie un appel `Homey.api(method, path, body)` d'un widget vers son api.js.
    /// Route constatée sur Homey 13 : /api/app/<appId>/widget/<widgetId>/api<path>.
    public func widgetAPI(_ ref: AppWidgetRef, method: String, path: String, body: JSONValue?) async throws -> JSONValue {
        let suffix = path.hasPrefix("/") ? path : "/" + path
        let data = try await send(
            method.uppercased(),
            "/api/app/\(escape(ref.appId))/widget/\(escape(ref.widgetId))/api\(suffix)",
            rawBody: body.flatMap { $0.isNull ? nil : $0 }
        )
        guard !data.isEmpty else { return .null }
        return (try? JSONDecoder().decode(JSONValue.self, from: data)) ?? .string(String(decoding: data, as: UTF8.self))
    }

    /// Traductions d'une app (utilisées par `Homey.__` dans ses widgets).
    public func appLocales(appId: String) async throws -> JSONValue {
        try await get("/api/manager/apps/app/\(escape(appId))/locale")
    }

    // MARK: Vidéo (ManagerVideos, spec de homey-api)

    /// Négociation WebRTC : envoie l'offre SDP complète du client (candidats inclus, pas de trickle),
    /// renvoie la réponse SDP de la caméra. `videoId` est `DeviceVideo.streamVideoId`.
    public func videoOffer(videoId: String, sdp: String) async throws -> VideoAnswer {
        let data = try await send("POST", "/api/manager/videos/video/\(escape(videoId))/offer", body: ["offer": .string(sdp)])
        let value = (try? JSONDecoder().decode(JSONValue.self, from: data)) ?? .string(String(decoding: data, as: UTF8.self))
        guard let answer = VideoAnswer(value) else { throw HomeyError.invalidResponse }
        return answer
    }

    /// Prolonge un flux WebRTC (caméras qui coupent au bout de quelques minutes).
    /// Certaines le refusent : les sonnettes Nest sur batterie répondent HTTP 500.
    public func videoKeepAlive(videoId: String, streamId: String) async throws {
        _ = try await send("POST", "/api/manager/videos/video/\(escape(videoId))/keep-alive",
                           body: ["streamId": .string(streamId)])
    }

    // MARK: Insights

    /// Points d'une courbe Insights. `logId` a la forme « homey:device:<id>:<capability> ».
    public func insightsEntries(logId: String, resolution: String) async throws -> [InsightPoint] {
        guard let separator = logId.lastIndex(of: ":") else { return [] }
        let uri = String(logId[..<separator])
        let id = String(logId[logId.index(after: separator)...])
        let query = resolution.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? resolution
        let value: JSONValue = try await get(
            "/api/manager/insights/log/\(escape(uri))/\(escape(id))/entry?resolution=\(query)"
        )
        return InsightPoint.parse(value)
    }

    /// Lecture brute d'une route (GET), pour les widgets et le diagnostic.
    public func getJSON(_ path: String) async throws -> JSONValue { try await get(path) }

    // MARK: Transport

    func get<T: Decodable>(_ path: String) async throws -> T {
        let data = try await send("GET", path, body: nil)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw HomeyError.decoding(path: path, message: String(describing: error))
        }
    }

    private func send(_ method: String, _ path: String, body: [String: JSONValue]?) async throws -> Data {
        try await send(method, path, rawBody: body.map { JSONValue.object($0) })
    }

    private func send(_ method: String, _ path: String, rawBody body: JSONValue?) async throws -> Data {
        guard let url = URL(string: baseURL.absoluteString + path) else { throw HomeyError.invalidResponse }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw HomeyError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            throw HomeyError.http(status: http.statusCode, body: String(decoding: data, as: UTF8.self))
        }
        return data
    }

    private func escape(_ component: String) -> String {
        component.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(["/"])) ?? component
    }
}
