import Foundation
import OSLog

/// Événement poussé par Homey : `uri` est l'émetteur (« homey:device:<id> », « homey:app:<appId> »…),
/// `name` l'événement (« capability » pour un appareil, nom libre pour une app).
public struct RealtimeEvent: Sendable {
    public let uri: String
    public let name: String
    public let data: JSONValue
}

public enum RealtimeStatus: Sendable, Equatable {
    case connecting
    case connected
    case disconnected(String)
}

/// Flux temps réel de la Web API locale, comme le fait la web app de Homey (relevé sur Homey 13.6) :
/// 1. websocket `/socket.io/?EIO=3&transport=websocket` (Socket.IO v2, pas de long polling) ;
/// 2. `handshakeClient` { token, homeyId } → { namespace } ;
/// 3. connexion à ce namespace, puis `subscribe` <uri> pour chaque émetteur suivi ;
/// 4. les événements arrivent sous le nom de l'uri : `[uri, événement, données]`.
/// Reconnexion automatique, avec attente croissante.
public actor HomeyRealtime {
    public nonisolated let events: AsyncStream<RealtimeEvent>
    public nonisolated let statuses: AsyncStream<RealtimeStatus>

    private let eventsContinuation: AsyncStream<RealtimeEvent>.Continuation
    private let statusContinuation: AsyncStream<RealtimeStatus>.Continuation
    private let baseURL: URL
    private let token: String
    private let homeyId: String?
    private let session: URLSession
    private let log = Logger(subsystem: "app.lucarne.mac", category: "realtime")

    private var runner: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var namespace: String?
    private var connectedNamespaces: Set<String> = []
    private var namespaceWaiters: [String: CheckedContinuation<Void, any Error>] = [:]
    private var pendingAcks: [Int: CheckedContinuation<JSONValue, any Error>] = [:]
    private var nextAckId = 0
    private var wanted: Set<String> = []
    private var subscribed: Set<String> = []
    private var lastReceived = Date()
    private var backoff: Double = 1
    private var deviceEventCount = 0
    private var lastCountLog = Date()

    public init(baseURL: URL, token: String, homeyId: String?, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.token = token
        self.homeyId = homeyId
        self.session = session
        (events, eventsContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(500))
        (statuses, statusContinuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(10))
    }

    public func start() {
        guard runner == nil else { return }
        runner = Task { await self.run() }
    }

    public func stop() {
        runner?.cancel()
        runner = nil
        socket?.cancel(with: .goingAway, reason: nil)
        cleanup(RealtimeError.stopped)
        eventsContinuation.finish()
        statusContinuation.finish()
    }

    /// Émetteurs à suivre ; les abonnements sont ajustés tout de suite si la connexion est établie.
    public func setSubscriptions(_ uris: Set<String>) async {
        wanted = uris
        await syncSubscriptions()
    }

    // MARK: Boucle de connexion

    private func run() async {
        while !Task.isCancelled {
            statusContinuation.yield(.connecting)
            do {
                try await runSession()
            } catch {
                if Task.isCancelled { break }
                log.notice("Connexion temps réel perdue : \(error.localizedDescription, privacy: .public)")
                statusContinuation.yield(.disconnected(error.localizedDescription))
            }
            cleanup(RealtimeError.closed)
            if Task.isCancelled { break }
            try? await Task.sleep(for: .seconds(backoff))
            backoff = min(backoff * 2, 60)
        }
    }

    private func runSession() async throws {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        components?.scheme = baseURL.scheme == "https" ? "wss" : "ws"
        components?.path = "/socket.io/"
        components?.queryItems = [URLQueryItem(name: "EIO", value: "3"), URLQueryItem(name: "transport", value: "websocket")]
        guard let url = components?.url else { throw RealtimeError.protocolError("adresse invalide") }

        let ws = session.webSocketTask(with: url)
        socket = ws
        lastReceived = Date()
        ws.resume()

        // Sans réponse en 15 s, on abandonne cette tentative.
        let watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            await self?.cancelIfNotReady(ws)
        }
        defer { watchdog.cancel() }

        // Paquet d'ouverture Engine.IO : 0{"sid":…,"pingInterval":…,"pingTimeout":…}
        let first: URLSessionWebSocketTask.Message
        do {
            first = try await ws.receive()
        } catch {
            // Échec de l'ouverture du websocket : le code HTTP dit pourquoi (429, 401…).
            if let status = (ws.response as? HTTPURLResponse)?.statusCode { throw RealtimeError.protocolError("HTTP \(status)") }
            throw error
        }
        guard case .string(let open) = first, open.first == "0" else {
            throw RealtimeError.protocolError("ouverture inattendue")
        }
        let config = (try? JSONDecoder().decode(JSONValue.self, from: Data(open.dropFirst().utf8))) ?? .null
        let pingInterval = (config.objectValue?["pingInterval"]?.doubleValue ?? 25_000) / 1000
        let pingTimeout = (config.objectValue?["pingTimeout"]?.doubleValue ?? 20_000) / 1000

        let receiver = Task { try await self.receiveLoop(ws) }
        defer { receiver.cancel() }
        let pinger = Task { await self.pingLoop(ws, interval: pingInterval, timeout: pingTimeout) }
        defer { pinger.cancel() }

        try await waitForNamespace("/")
        var handshake: [String: JSONValue] = ["token": .string(token)]
        if let homeyId { handshake["homeyId"] = .string(homeyId) }
        let reply = try await emit(namespace: "/", ["handshakeClient", .object(handshake)])
        guard case .array(let args) = reply else { throw RealtimeError.protocolError("réponse de handshake") }
        if let error = args.first, !error.isNull { throw RealtimeError.refused(Self.describe(error)) }
        guard let ns = args.dropFirst().first?.objectValue?["namespace"]?.stringValue else {
            throw RealtimeError.protocolError("namespace absent")
        }

        try await send(SocketIOPacket(kind: .connect, namespace: ns))
        try await waitForNamespace(ns)
        namespace = ns
        backoff = 1
        log.notice("Temps réel connecté")
        statusContinuation.yield(.connected)
        await syncSubscriptions()

        try await receiver.value
    }

    private func cancelIfNotReady(_ ws: URLSessionWebSocketTask) {
        if socket === ws, namespace == nil { ws.cancel(with: .goingAway, reason: nil) }
    }

    private func cleanup(_ error: RealtimeError) {
        socket = nil
        namespace = nil
        connectedNamespaces = []
        subscribed = []
        for waiter in namespaceWaiters.values { waiter.resume(throwing: error) }
        namespaceWaiters = [:]
        for ack in pendingAcks.values { ack.resume(throwing: error) }
        pendingAcks = [:]
    }

    // MARK: Réception

    private func receiveLoop(_ ws: URLSessionWebSocketTask) async throws {
        while !Task.isCancelled {
            let message = try await ws.receive()
            lastReceived = Date()
            guard case .string(let text) = message else { continue }
            try await handle(text)
        }
    }

    private func handle(_ text: String) async throws {
        switch text.first {
        case "2": try await sendRaw("3") // ping du serveur (Engine.IO v4) : on répond
        case "3": break // pong
        case "1": throw RealtimeError.closed
        case "4":
            guard let packet = SocketIOPacket.decode(String(text.dropFirst())) else { return }
            handle(packet)
        default: break
        }
    }

    private func handle(_ packet: SocketIOPacket) {
        switch packet.kind {
        case .connect:
            connectedNamespaces.insert(packet.namespace)
            namespaceWaiters.removeValue(forKey: packet.namespace)?.resume()
        case .error:
            let message = packet.payload.map(Self.describe) ?? "erreur"
            namespaceWaiters.removeValue(forKey: packet.namespace)?.resume(throwing: RealtimeError.refused(message))
        case .disconnect:
            if packet.namespace == namespace { socket?.cancel(with: .goingAway, reason: nil) }
        case .ack:
            guard let id = packet.ackId else { return }
            pendingAcks.removeValue(forKey: id)?.resume(returning: packet.payload ?? .array([]))
        case .event:
            guard packet.namespace == namespace, case .array(let items)? = packet.payload,
                  let uri = items.first?.stringValue else { return }
            let name = items.count > 2 ? (items[1].stringValue ?? "") : ""
            let data = items.count > 2 ? items[2] : (items.count > 1 ? items[1] : .null)
            // Journal : chaque événement d'app (rares), et un décompte des événements d'appareils par minute.
            if uri.hasPrefix("homey:device:") {
                deviceEventCount += 1
                if Date().timeIntervalSince(lastCountLog) >= 60 {
                    log.notice("\(self.deviceEventCount) événement(s) d'appareils depuis \(Int(Date().timeIntervalSince(self.lastCountLog))) s")
                    deviceEventCount = 0
                    lastCountLog = Date()
                }
            } else {
                log.notice("Événement \(uri, privacy: .public) « \(name, privacy: .public) »")
            }
            eventsContinuation.yield(RealtimeEvent(uri: uri, name: name, data: data))
        }
    }

    // MARK: Émission

    private func sendRaw(_ text: String) async throws {
        guard let socket else { throw RealtimeError.closed }
        try await socket.send(.string(text))
    }

    private func send(_ packet: SocketIOPacket) async throws {
        try await sendRaw("4" + packet.encoded())
    }

    /// Émet un événement et attend son accusé (10 s au plus).
    private func emit(namespace: String, _ args: [JSONValue]) async throws -> JSONValue {
        nextAckId += 1
        let id = nextAckId
        try await send(SocketIOPacket(kind: .event, namespace: namespace, ackId: id, payload: .array(args)))
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            await self?.expireAck(id)
        }
        return try await withCheckedThrowingContinuation { pendingAcks[id] = $0 }
    }

    private func expireAck(_ id: Int) {
        pendingAcks.removeValue(forKey: id)?.resume(throwing: RealtimeError.timeout)
    }

    private func waitForNamespace(_ ns: String) async throws {
        if connectedNamespaces.contains(ns) { return }
        try await withCheckedThrowingContinuation { namespaceWaiters[ns] = $0 }
    }

    private func pingLoop(_ ws: URLSessionWebSocketTask, interval: Double, timeout: Double) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(interval))
            if Task.isCancelled { return }
            if Date().timeIntervalSince(lastReceived) > interval + timeout {
                ws.cancel(with: .goingAway, reason: nil)
                return
            }
            try? await sendRaw("2")
        }
    }

    // MARK: Abonnements

    private func syncSubscriptions() async {
        guard let ns = namespace else { return }
        for uri in wanted.subtracting(subscribed) {
            subscribed.insert(uri) // avant l'attente : évite un double abonnement
            do {
                let reply = try await emit(namespace: ns, ["subscribe", .string(uri)])
                if case .array(let args) = reply, let error = args.first, !error.isNull {
                    subscribed.remove(uri)
                    log.error("Abonnement refusé (\(uri.split(separator: ":").prefix(2).joined(separator: ":"), privacy: .public)) : \(Self.describe(error), privacy: .public)")
                }
            } catch {
                subscribed.remove(uri)
            }
        }
        for uri in subscribed.subtracting(wanted) {
            subscribed.remove(uri)
            try? await send(SocketIOPacket(kind: .event, namespace: ns, payload: .array(["unsubscribe", .string(uri)])))
        }
    }

    static func describe(_ value: JSONValue) -> String {
        if let text = value.stringValue { return text }
        if let message = value.objectValue?["message"]?.stringValue { return message }
        return String(describing: value)
    }
}

public enum RealtimeError: Error, LocalizedError, Sendable {
    case closed, stopped, timeout
    case refused(String)
    case protocolError(String)

    public var errorDescription: String? {
        switch self {
        case .closed: "Connexion fermée."
        case .stopped: "Arrêté."
        case .timeout: "Pas de réponse de Homey."
        case .refused(let message): "Refusé par Homey : \(message)"
        case .protocolError(let detail): "Réponse inattendue de Homey (\(detail))."
        }
    }
}
