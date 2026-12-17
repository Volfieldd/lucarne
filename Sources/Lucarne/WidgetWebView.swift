import AppKit
import HomeyKit
import OSLog
import SwiftUI
import WebKit

/// Héberge un widget d'app Homey comme le fait l'app mobile : la page du widget (servie par Homey) tourne
/// dans une iframe, et dialogue avec son hôte via le protocole CrossFrame de Homey
/// (`postMessage` de chaînes « CF2_MESSAGE » + JSON encodé en hexadécimal).
/// L'hôte (cette vue) répond à getInitialData, ready, setHeight, api, popup, emit, registerRealtimeListener.
/// Journal des widgets : `log show --last 10m --predicate 'subsystem == "app.lucarne.mac"'`.
let widgetLog = Logger(subsystem: "app.lucarne.mac", category: "widgets")

/// Widgets web gardés en mémoire entre deux passages sur leur dashboard : pas de rechargement de la page,
/// ni de saut de hauteur. Indexés par instance de widget et adresse de page.
@MainActor
final class WidgetWebViewCache {
    static let shared = WidgetWebViewCache()
    private var entries: [String: WidgetWebView.Coordinator] = [:]

    static func key(instanceId: String, pageURL: URL) -> String { "\(instanceId)|\(pageURL.absoluteString)" }

    func coordinator(for key: String) -> WidgetWebView.Coordinator? { entries[key] }
    func store(_ coordinator: WidgetWebView.Coordinator, for key: String) { entries[key] = coordinator }

    /// Libère les widgets qui ne sont plus dans aucun dashboard (ou tous, à la déconnexion).
    func keepOnly(instanceIds: Set<String>?) {
        for (key, coordinator) in entries {
            let instanceId = String(key.prefix { $0 != "|" })
            if let instanceIds, instanceIds.contains(instanceId) { continue }
            coordinator.release()
            entries[key] = nil
        }
    }
}

struct WidgetWebView: NSViewRepresentable {
    /// Instance du widget dans le dashboard (clé du cache).
    let instanceId: String
    let pageURL: URL
    let homeyURL: URL
    /// Traite un message du widget ; renvoie la valeur de la réponse, ou lève une erreur transmise au widget.
    let handle: @MainActor (_ event: String, _ data: JSONValue) async throws -> JSONValue
    /// Hauteur demandée par le widget (ready / setHeight) : points, ou « 50% » de la largeur.
    let onHeight: @MainActor (JSONValue) -> Void
    /// `Homey.on(nom, …)` : abonne le widget à un événement temps réel de son app ; renvoie un jeton de désabonnement.
    let subscribe: @MainActor (_ event: String, _ deliver: @escaping @MainActor (JSONValue) -> Void) -> UUID
    let unsubscribe: @MainActor ([UUID]) -> Void

    private var cacheKey: String { WidgetWebViewCache.key(instanceId: instanceId, pageURL: pageURL) }

    func makeCoordinator() -> Coordinator {
        if let cached = WidgetWebViewCache.shared.coordinator(for: cacheKey) {
            cached.parent = self
            return cached
        }
        let coordinator = Coordinator(self)
        WidgetWebViewCache.shared.store(coordinator, for: cacheKey)
        return coordinator
    }

    /// Un conteneur neuf à chaque fois ; la WKWebView, elle, vient du cache quand le widget a déjà été affiché.
    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        let webView = context.coordinator.webView ?? makeWebView(coordinator: context.coordinator)
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        container.addSubview(webView)
        return container
    }

    private func makeWebView(coordinator: Coordinator) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Dans la page du widget (iframe) : compatibilité souris, et erreurs JS remontées au journal.
        configuration.userContentController.addUserScript(WKUserScript(
            source: Self.widgetFrameScript, injectionTime: .atDocumentStart, forMainFrameOnly: false
        ))
        configuration.userContentController.add(WeakScriptHandler(coordinator), name: "homey")
        configuration.userContentController.add(WeakScriptHandler(coordinator), name: "homeyLog")
        let webView = PassthroughWebView(frame: .zero, configuration: configuration)
        webView.setValue(false, forKey: "drawsBackground") // fond transparent, la carte fait le fond
        webView.underPageBackgroundColor = .clear
        webView.isInspectable = true // Safari › Développement › Lucarne
        coordinator.webView = webView
        webView.loadHTMLString(Self.hostPage(src: pageURL.absoluteString), baseURL: homeyURL)
        return webView
    }

    func updateNSView(_ container: NSView, context: Context) {
        context.coordinator.parent = self
    }

    /// La carte disparaît (autre dashboard) : la page reste en mémoire, abonnée aux événements de son app.
    static func dismantleNSView(_ container: NSView, coordinator: Coordinator) {
        if coordinator.webView?.superview === container { coordinator.webView?.removeFromSuperview() }
    }

    // MARK: Pont JavaScript ↔ natif

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler {
        var parent: WidgetWebView
        /// Retenue ici : c'est le cache qui garde la page en vie entre deux affichages.
        var webView: WKWebView?
        var listenerTokens: [UUID] = []
        /// Dernière hauteur demandée par la page, rendue à la carte quand elle revient.
        var lastHeight: JSONValue?

        init(_ parent: WidgetWebView) { self.parent = parent }

        /// Fin de vie : désabonnement et fermeture de la page.
        func release() {
            parent.unsubscribe(listenerTokens)
            listenerTokens = []
            webView?.configuration.userContentController.removeScriptMessageHandler(forName: "homey")
            webView?.configuration.userContentController.removeScriptMessageHandler(forName: "homeyLog")
            webView?.removeFromSuperview()
            webView = nil
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if message.name == "homeyLog" {
                widgetLog.notice("page \(self.parent.pageURL.path, privacy: .public) — \(String(describing: message.body), privacy: .public)")
                return
            }
            guard let body = message.body as? [String: Any], let event = body["event"] as? String else { return }
            widgetLog.notice("message \(event, privacy: .public) de \(self.parent.pageURL.path, privacy: .public)")
            let callbackId = body["callbackId"] as? Int
            let data = Self.jsonValue(from: body["data"])

            if event == "ready" || event == "setHeight", case .object(let object) = data, let height = object["height"] {
                lastHeight = height
                parent.onHeight(height)
            }
            // Messages sans callbackId (ex. « ready ») : pas de réponse attendue.
            guard let callbackId else { return }

            // Homey.on : pas de réponse, mais chaque événement de l'app est renvoyé sur ce callbackId.
            if event == "registerRealtimeListener", let name = data.stringValue {
                let token = parent.subscribe(name) { [weak self] payload in
                    self?.deliver(callbackId, payload)
                }
                listenerTokens.append(token)
                return
            }

            Task { @MainActor in
                do {
                    let result = try await parent.handle(event, data)
                    reply(callbackId, error: nil, result: result)
                } catch {
                    widgetLog.error("\(event, privacy: .public) a échoué : \(error.localizedDescription, privacy: .public)")
                    reply(callbackId, error: error.localizedDescription, result: .null)
                }
            }
        }

        private func reply(_ callbackId: Int, error: String?, result: JSONValue) {
            let encoder = JSONEncoder()
            let resultJSON = (try? String(decoding: encoder.encode(result), as: UTF8.self)) ?? "null"
            let errorJSON = error.flatMap { try? String(decoding: encoder.encode($0), as: UTF8.self) } ?? "null"
            webView?.evaluateJavaScript("window.__homeyReply(\(callbackId), \(errorJSON), \(resultJSON))")
        }

        private func deliver(_ callbackId: Int, _ payload: JSONValue) {
            let json = (try? String(decoding: JSONEncoder().encode(payload), as: UTF8.self)) ?? "null"
            webView?.evaluateJavaScript("window.__homeyEvent(\(callbackId), \(json))")
        }

        static func jsonValue(from object: Any?) -> JSONValue {
            guard let object, !(object is NSNull),
                  JSONSerialization.isValidJSONObject([object]),
                  let data = try? JSONSerialization.data(withJSONObject: [object]),
                  case .array(let wrapped)? = try? JSONDecoder().decode(JSONValue.self, from: data),
                  let value = wrapped.first
            else { return .null }
            return value
        }
    }

    /// La molette fait défiler le panneau, pas le widget (sa hauteur est déjà ajustée à son contenu).
    final class PassthroughWebView: WKWebView {
        override func scrollWheel(with event: NSEvent) {
            if let scrollView = enclosingScrollView {
                scrollView.scrollWheel(with: event)
            } else {
                nextResponder?.scrollWheel(with: event)
            }
        }
    }

    /// Évite le cycle de rétention WKUserContentController → handler.
    private final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
        weak var target: (any WKScriptMessageHandler)?
        init(_ target: any WKScriptMessageHandler) { self.target = target }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(controller, didReceive: message)
        }
    }

    // MARK: Page hôte

    /// Injecté dans la page du widget.
    /// - `Homey.hapticFeedback()` lève une exception si aucun « touchend » n'a eu lieu dans les 500 ms :
    ///   à la souris il n'y en a jamais, et le gestionnaire de clic du widget s'arrêtait là.
    ///   On émet donc un « touchend » à chaque relâchement de bouton.
    /// - Les erreurs JS du widget vont au journal (diagnostic).
    private static let widgetFrameScript = """
    (function () {
      if (window.top === window) return;
      window.addEventListener('pointerup', () => window.dispatchEvent(new Event('touchend')), true);
      const post = (kind, text) => { try { window.webkit.messageHandlers.homeyLog.postMessage(kind + ': ' + text); } catch (e) {} };
      window.addEventListener('error', (e) => post('erreur', e.message + ' (' + (e.filename || '') + ':' + e.lineno + ')'));
      window.addEventListener('unhandledrejection', (e) => post('rejet', String((e.reason && e.reason.message) || e.reason)));
      const original = console.error.bind(console);
      console.error = (...args) => { post('console', args.map(String).join(' ')); original(...args); };
    })();
    """

    private static func hostPage(src: String) -> String {
        let escapedSrc = src
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        return """
        <!doctype html>
        <html><head><meta charset="utf-8">
        <style>
          html, body { margin: 0; padding: 0; height: 100%; background: transparent; overflow: hidden; }
          iframe { border: 0; width: 100%; height: 100%; display: block; background: transparent; }
        </style></head>
        <body>
        <iframe id="w" src="\(escapedSrc)" allowtransparency="true"></iframe>
        <script>
          const PREFIX = 'CF2_MESSAGE';
          const frame = document.getElementById('w');
          function hexEncode(s) { let r = ''; for (let i = 0; i < s.length; i++) r += ('000' + s.charCodeAt(i).toString(16)).slice(-4); return r; }
          function hexDecode(s) { const h = s.match(/.{1,4}/g) || []; let r = ''; for (const x of h) r += String.fromCharCode(parseInt(x, 16)); return r; }
          window.addEventListener('message', (e) => {
            if (e.source !== frame.contentWindow) return;
            if (typeof e.data !== 'string' || e.data.indexOf(PREFIX) !== 0) return;
            let msg;
            try { msg = JSON.parse(hexDecode(e.data.substr(PREFIX.length))); } catch (err) { return; }
            if (!msg || msg.type !== 'tx') return;
            window.webkit.messageHandlers.homey.postMessage({
              event: msg.event,
              data: msg.data === undefined ? null : msg.data,
              callbackId: msg.callbackId,
            });
          });
          window.__homeyEvent = function (callbackId, data) {
            frame.contentWindow.postMessage(PREFIX + hexEncode(JSON.stringify({ type: 'cb', args: [data], callbackId })), '*');
          };
          window.__homeyReply = function (callbackId, error, result) {
            const args = [error ? { type: 'Error', data: String(error) } : null, result === undefined ? null : result];
            frame.contentWindow.postMessage(PREFIX + hexEncode(JSON.stringify({ type: 'cb', args, callbackId })), '*');
          };
        </script>
        </body></html>
        """
    }
}
