import Foundation
import Network

/// Une Homey annoncée sur le réseau local via mDNS / Bonjour (`_homey._tcp`).
public struct DiscoveredHomey: Sendable, Hashable, Identifiable {
    /// Identifiant Homey (TXT `id`), ou nom du service à défaut.
    public let id: String
    public let name: String
    /// Modèle annoncé (TXT `model`), ex. « shs » pour Homey Self-Hosted Server.
    public let model: String?
    public let version: String?
    public let url: URL

    /// Construit l'entrée à partir du service résolu. Renvoie nil si l'adresse est inutilisable.
    public init?(serviceName: String, txt: [String: String], host: String, port: Int) {
        // Retire un éventuel suffixe d'interface (« fe80::1%en0 ») et met les IPv6 entre crochets.
        let bareHost = host.split(separator: "%").first.map(String.init) ?? host
        let urlHost = bareHost.contains(":") ? "[\(bareHost)]" : bareHost
        guard !bareHost.isEmpty, (1...65535).contains(port),
              let url = URL(string: "http://\(urlHost):\(port)")
        else { return nil }
        self.id = txt["id"].flatMap { $0.isEmpty ? nil : $0 } ?? serviceName
        self.name = txt["name"].flatMap { $0.isEmpty ? nil : $0 } ?? serviceName
        self.model = txt["model"]
        self.version = txt["version"]
        self.url = url
    }

    /// Libellé du modèle pour l'interface.
    public var modelDescription: String {
        switch model {
        case "shs": "Homey Self-Hosted Server"
        case nil, "": "Homey"
        case let model?: "Homey (\(model))"
        }
    }
}

/// Recherche les Homey du réseau local. Le flux publie la liste complète à chaque changement
/// et arrête la recherche quand il n'est plus écouté (fin de la `Task` qui l'itère).
///
/// Le .app doit déclarer `_homey._tcp` dans `NSBonjourServices` (Info.plist), sinon macOS bloque la recherche.
public final class HomeyDiscovery: @unchecked Sendable {
    public static let serviceType = "_homey._tcp"

    // Tout l'état mutable est confiné à cette file.
    private let queue = DispatchQueue(label: "app.lucarne.discovery")
    private var browser: NWBrowser?
    private var resolved: [String: DiscoveredHomey] = [:]
    private var resolving: [String: NWConnection] = [:]
    private var continuation: AsyncStream<[DiscoveredHomey]>.Continuation?

    public init() {}

    public func results() -> AsyncStream<[DiscoveredHomey]> {
        AsyncStream { continuation in
            queue.async { self.start(continuation) }
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.queue.async { self.stop() }
            }
        }
    }

    // MARK: Recherche

    private func start(_ continuation: AsyncStream<[DiscoveredHomey]>.Continuation) {
        stop()
        self.continuation = continuation
        let browser = NWBrowser(
            for: .bonjourWithTXTRecord(type: Self.serviceType, domain: nil),
            using: NWParameters()
        )
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            self?.update(results)
        }
        browser.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.stop() }
        }
        self.browser = browser
        browser.start(queue: queue)
    }

    private func stop() {
        browser?.cancel()
        browser = nil
        resolving.values.forEach { $0.cancel() }
        resolving = [:]
        resolved = [:]
        continuation?.finish()
        continuation = nil
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        var present: Set<String> = []
        for result in results {
            guard case .service(let name, _, _, _) = result.endpoint else { continue }
            present.insert(name)
            if resolved[name] == nil, resolving[name] == nil {
                resolve(result, name: name)
            }
        }
        // Retire les Homey qui ne s'annoncent plus.
        for name in resolved.keys where !present.contains(name) { resolved[name] = nil }
        for (name, connection) in resolving where !present.contains(name) {
            connection.cancel()
            resolving[name] = nil
        }
        publish()
    }

    // MARK: Résolution en adresse IP

    /// Ouvre une connexion TCP éphémère vers le service pour obtenir son adresse IPv4 et son port.
    /// On garde l'IP plutôt que le nom .local : sur Docker, ce nom change à chaque recréation du conteneur.
    private func resolve(_ result: NWBrowser.Result, name: String) {
        let txt: [String: String]
        if case .bonjour(let record) = result.metadata { txt = record.dictionary } else { txt = [:] }

        let parameters = NWParameters.tcp
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = .v4
        }
        let connection = NWConnection(to: result.endpoint, using: parameters)
        resolving[name] = connection

        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .ready:
                if case .hostPort(let host, let port)? = connection.currentPath?.remoteEndpoint,
                   let homey = DiscoveredHomey(serviceName: name, txt: txt, host: "\(host)", port: Int(port.rawValue)) {
                    self.resolved[name] = homey
                    self.publish()
                }
                connection.cancel()
                self.resolving[name] = nil
            case .failed, .waiting:
                connection.cancel()
                self.resolving[name] = nil
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func publish() {
        let list = resolved.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        continuation?.yield(list)
    }
}
