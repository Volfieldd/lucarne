import AppKit
import HomeyKit
import OSLog
import SwiftUI
import WebKit

/// Journal de la vidéo : `log show --last 10m --predicate 'subsystem == "app.lucarne.mac" AND category == "video"'`.
let videoLog = Logger(subsystem: "app.lucarne.mac", category: "video")

/// Direct d'une caméra Homey, en WebRTC, dans une WKWebView (WebKit sait recevoir du WebRTC, sans bibliothèque).
///
/// 1. La page crée une RTCPeerConnection en réception seule (audio, vidéo, puis canal de données si la caméra
///    le demande), attend la fin de la collecte ICE et renvoie l'offre complète (pas de trickle).
/// 2. Swift la poste à `POST /api/manager/videos/video/<id>/offer`, avec la clé API (le JS ne la voit jamais),
///    et rend `answerSdp` à la page.
/// 3. Keep-alive toutes les minutes si la caméra a donné un `streamId` (les sonnettes Nest sur batterie le refusent).
///
/// Réactivité : les sessions sont créées dès le chargement des dashboards (page chargée, offre préparée
/// à l'avance), le direct démarre dès le clic sur l'icône de la barre des menus ou le raccourci, et la dernière
/// image reste affichée pendant la connexion.
///
/// Le flux ne tourne que panneau ouvert, et au plus 5 minutes d'affilée : une sonnette sur batterie ne doit pas
/// rester en direct parce que le panneau est resté ouvert. Une session par carte (instance de widget), gardée en
/// mémoire : deux cartes de la même caméra visibles en même temps ont chacune leur lecteur.
@MainActor
@Observable
final class CameraSession {
    enum State: Equatable {
        case idle
        case connecting
        case playing
        /// Flux terminé normalement (expiration, limite de durée) : on propose de reprendre.
        case ended(String)
        case failed(String)
    }

    private(set) var state: State = .idle
    var muted = true {
        didSet { evaluate("setMuted(\(muted))") }
    }
    /// Largeur / hauteur de l'image, retenue par vidéo pour que la carte ait la bonne taille dès l'ouverture.
    private(set) var aspectRatio: CGFloat
    /// Heure de la dernière image gardée par la page (affichée tant que le direct ne tourne pas).
    private(set) var lastFrameAt: Date?

    let videoId: String
    @ObservationIgnored let webView: WKWebView
    @ObservationIgnored private let dataChannel: Bool
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var pageReady = false
    @ObservationIgnored private var startRequested = false
    @ObservationIgnored private var bridge: Bridge?
    /// Vue qui affiche la vidéo en ce moment.
    @ObservationIgnored fileprivate weak var host: CameraHostView?
    /// La carte était à l'écran quand le panneau s'est fermé, en lecture automatique : on relance dès le clic.
    @ObservationIgnored private var resumeOnOpen = false
    /// Mesures de la connexion en cours (ms depuis le démarrage).
    @ObservationIgnored private var startedAt = Date()
    @ObservationIgnored private var trigger = ""
    @ObservationIgnored private var marks: [String] = []

    /// 5 minutes ; LUCARNE_CAMERA_MAX=<secondes> la raccourcit pour tester la fin du direct.
    static let maxDuration: Duration = .seconds(
        ProcessInfo.processInfo.environment["LUCARNE_CAMERA_MAX"].flatMap(Int.init) ?? 5 * 60
    )
    static let keepAliveInterval: Duration = .seconds(60)
    static let connectTimeout: Duration = .seconds(20)

    private static var sessions: [String: CameraSession] = [:]

    /// Session d'une carte caméra, indexée par instance de widget : une WKWebView ne peut être que dans une vue
    /// à la fois, et deux cartes de la même caméra peuvent être à l'écran ensemble.
    static func session(widgetId: String, videoId: String, dataChannel: Bool) -> CameraSession {
        if let existing = sessions[widgetId], existing.videoId == videoId { return existing }
        let session = CameraSession(videoId: videoId, dataChannel: dataChannel)
        sessions[widgetId]?.dispose()
        sessions[widgetId] = session
        return session
    }

    /// Libère les sessions des cartes disparues (widget supprimé, caméra retirée), ou toutes (`nil`, déconnexion) :
    /// sinon chacune garderait sa page, sa dernière image et sa connexion préparée, renouvelée toutes les 9 minutes.
    static func keepOnly(widgetIds: Set<String>?) {
        for (id, session) in sessions where !(widgetIds?.contains(id) ?? false) {
            session.dispose()
            sessions[id] = nil
        }
    }

    /// Crée à l'avance les sessions des caméras des dashboards : page chargée et offre prête avant le premier clic.
    /// À la création, une caméra en lecture automatique du dashboard affiché est relancée dès le premier clic
    /// (si elle est dans une autre colonne, le filet de `panelWillOpen` l'arrête, une fois).
    static func prewarm(_ snapshot: HomeySnapshot, currentDashboard: Dashboard?) {
        let current = Set(currentDashboard?.widgets.map(\.id) ?? [])
        var cameras: Set<String> = []
        for widget in snapshot.dashboards.flatMap(\.widgets) where widget.kind == .cameraLive {
            guard let video = snapshot.device(widget.data.deviceId)?.video(widget.string("deviceVideoId")),
                  let videoId = video.streamVideoId else { continue }
            cameras.insert(widget.id)
            let isNew = sessions[widget.id]?.videoId != videoId
            let session = session(widgetId: widget.id, videoId: videoId, dataChannel: video.wantsDataChannel)
            if isNew, current.contains(widget.id), widget.bool("autoplay") == true { session.resumeOnOpen = true }
        }
        keepOnly(widgetIds: cameras)
    }

    /// Clic sur l'icône de la barre des menus, ou raccourci : relance tout de suite les caméras qui étaient
    /// à l'écran à la dernière fermeture, sans attendre que le panneau soit affiché. Si le clic ferme le panneau
    /// (carte visible), rien ne se passe.
    static func panelWillOpen(trigger: String) {
        for session in sessions.values where session.resumeOnOpen && session.host?.isShown != true {
            session.start(trigger: trigger)
            // Filet : si la carte n'apparaît pas (autre dashboard, panneau pas ouvert), on arrête.
            let token = session.generation
            session.tasks.append(Task { [weak session] in
                try? await Task.sleep(for: .seconds(3))
                guard let session, session.generation == token, session.host?.isShown != true else { return }
                videoLog.notice("Caméra \(session.videoId.prefix(8), privacy: .public) : carte absente après le clic")
                session.resumeOnOpen = false
                session.stop()
            })
        }
    }

    private init(videoId: String, dataChannel: Bool) {
        self.videoId = videoId
        self.dataChannel = dataChannel
        let stored = UserDefaults.standard.double(forKey: Self.aspectKey(videoId))
        aspectRatio = stored > 0 ? stored : 16 / 9

        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        webView = CameraWebView(frame: NSRect(x: 0, y: 0, width: 320, height: 240), configuration: configuration)
        webView.isInspectable = true
        let bridge = Bridge()
        self.bridge = bridge
        configuration.userContentController.add(bridge, name: "camera")
        bridge.session = self
        // localhost est un contexte sûr : RTCPeerConnection y est disponible. Rien n'est chargé depuis le réseau.
        webView.loadHTMLString(Self.page, baseURL: URL(string: "https://localhost/"))
    }

    // MARK: Commandes

    func start(trigger: String = "carte") {
        guard state != .connecting, state != .playing else { return }
        reset(prepareNext: false)
        state = .connecting
        startedAt = Date()
        self.trigger = trigger
        marks = []
        if pageReady { evaluate("start(\(dataChannel), \(muted))") } else { startRequested = true }
        let token = generation
        tasks.append(Task { [weak self] in
            try? await Task.sleep(for: Self.connectTimeout)
            guard let self, self.generation == token, self.state == .connecting else { return }
            self.fail("La caméra ne répond pas", detail: "délai dépassé")
        })
    }

    /// Arrête le flux. `state` dit ce que la carte affiche ensuite.
    func stop(_ next: State = .idle) {
        guard state != .idle || next != .idle else { return }
        if state == .playing || state == .connecting {
            videoLog.notice("Caméra \(self.videoId.prefix(8), privacy: .public) : arrêt (\(String(describing: next), privacy: .public))")
        }
        reset(prepareNext: true)
        state = next
    }

    /// Le panneau s'ouvre ou se ferme, ou la carte change de dashboard.
    /// `host` est la vue qui signale : une carte qui s'en va ne coupe pas le flux repris par une autre carte
    /// (même caméra sur le dashboard suivant, ou vue recréée par SwiftUI).
    fileprivate func visibilityChanged(_ visible: Bool, host: CameraHostView, autoplay: Bool) {
        if visible {
            if autoplay, state == .idle { start() }
        } else {
            if let current = webView.superview, current !== host, current.window?.isVisible == true { return }
            // Fenêtre cachée (et non carte défilée hors de vue, ou retirée) : c'est le panneau qui se ferme.
            resumeOnOpen = autoplay && host.isWindowHidden
            stop()
        }
    }

    /// Session abandonnée : flux coupé, minuteries annulées, page vidée (ferme aussi la connexion préparée).
    private func dispose() {
        stop()
        resumeOnOpen = false
        generation += 1
        tasks.forEach { $0.cancel() }
        tasks = []
        pageReady = false
        webView.removeFromSuperview()
        webView.configuration.userContentController.removeScriptMessageHandler(forName: "camera")
        webView.loadHTMLString("", baseURL: nil)
        videoLog.debug("Caméra \(self.videoId.prefix(8), privacy: .public) : session libérée")
    }

    private func reset(prepareNext: Bool) {
        generation += 1
        tasks.forEach { $0.cancel() }
        tasks = []
        startRequested = false
        evaluate(prepareNext ? "stop(\(dataChannel))" : "reset()")
    }

    private func fail(_ message: String, detail: String) {
        videoLog.error("Caméra \(self.videoId.prefix(8), privacy: .public) : \(message, privacy: .public) — \(detail, privacy: .public)")
        reset(prepareNext: true)
        state = .failed(message)
    }

    private func evaluate(_ script: String) {
        guard pageReady else { return }
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func mark(_ label: String) {
        marks.append("\(label) \(Int(Date().timeIntervalSince(startedAt) * 1000))")
    }

    // MARK: Messages de la page

    fileprivate func receive(_ body: [String: Any]) {
        guard let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            pageReady = true
            if startRequested {
                startRequested = false
                evaluate("start(\(dataChannel), \(muted))")
            } else {
                evaluate("prepare(\(dataChannel))")
            }
        case "offer":
            guard state == .connecting, let sdp = body["sdp"] as? String else { return }
            mark((body["prepared"] as? Bool) == true ? "offre (préparée)" : "offre")
            negotiate(sdp)
        case "playing":
            guard state == .connecting || state == .playing else { return }
            if state == .connecting {
                mark("image")
                videoLog.notice("Caméra \(self.videoId.prefix(8), privacy: .public) [\(self.trigger, privacy: .public)] : \(self.marks.joined(separator: ", "), privacy: .public) ms")
            }
            state = .playing
        case "size":
            guard let width = body["w"] as? Double, let height = body["h"] as? Double, width > 0, height > 0 else { return }
            let ratio = width / height
            if abs(ratio - aspectRatio) > 0.01 {
                aspectRatio = ratio
                UserDefaults.standard.set(ratio, forKey: Self.aspectKey(videoId))
            }
        case "frame":
            lastFrameAt = Date()
        case "mark":
            guard let label = body["label"] as? String else { return }
            if state == .connecting { mark(label) } else if state == .playing, label.hasPrefix("décodée") {
                videoLog.notice("Caméra \(self.videoId.prefix(8), privacy: .public) : \(label, privacy: .public) à \(Int(Date().timeIntervalSince(self.startedAt) * 1000)) ms")
            }
        case "state":
            let value = body["value"] as? String ?? ""
            if value == "connected", state == .connecting { mark("connecté") }
            connectionChanged(value)
        case "stalled":
            if state == .playing { stop(.ended("Direct terminé")) }
        case "error":
            guard state == .connecting || state == .playing else { return }
            fail("Lecture impossible", detail: body["text"] as? String ?? "?")
        default:
            break
        }
    }

    private func negotiate(_ offer: String) {
        let token = generation
        tasks.append(Task { [weak self] in
            guard let self else { return }
            do {
                let answer = try await AppModel.shared.videoOffer(videoId: videoId, sdp: offer)
                guard generation == token else { return }
                mark("réponse")
                evaluate("applyAnswer(\(Self.jsString(answer.sdp)))")
                schedule(streamId: answer.streamId, token: token)
            } catch {
                guard generation == token else { return }
                fail(Self.message(for: error), detail: String(error.localizedDescription.prefix(300)))
            }
        })
    }

    /// Limite de durée et keep-alive.
    private func schedule(streamId: String?, token: Int) {
        tasks.append(Task { [weak self] in
            try? await Task.sleep(for: Self.maxDuration)
            guard let self, self.generation == token else { return }
            self.stop(.ended("Direct mis en pause pour ménager la caméra"))
        })
        guard let streamId else { return }
        tasks.append(Task { [weak self] in
            while true {
                try? await Task.sleep(for: Self.keepAliveInterval)
                guard let self, self.generation == token, !Task.isCancelled else { return }
                do {
                    try await AppModel.shared.videoKeepAlive(videoId: self.videoId, streamId: streamId)
                } catch {
                    // Les sonnettes Nest sur batterie refusent : le flux dure ce que la caméra accorde.
                    videoLog.notice("Caméra \(self.videoId.prefix(8), privacy: .public) : keep-alive refusé, on n'insiste pas")
                    return
                }
            }
        })
    }

    private func connectionChanged(_ value: String) {
        switch value {
        case "failed":
            if state == .playing { stop(.ended("Direct terminé")) }
            else if state == .connecting { fail("Connexion impossible", detail: "ICE en échec") }
        case "disconnected":
            // Souvent passager : on laisse 5 s au flux pour revenir.
            let token = generation
            tasks.append(Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard let self, self.generation == token else { return }
                let result = try? await self.webView.evaluateJavaScript("pc ? pc.connectionState : 'closed'")
                guard self.generation == token, (result as? String) != "connected" else { return }
                if self.state == .playing { self.stop(.ended("Direct terminé")) }
            })
        default:
            break
        }
    }

    // MARK: Outils

    private static func aspectKey(_ videoId: String) -> String { "cameraAspect.\(videoId)" }

    /// Message court pour la carte ; le détail va au journal.
    static func message(for error: Error) -> String {
        switch error {
        case HomeyError.http(401, _), HomeyError.http(403, _): "Clé API sans accès aux caméras"
        case HomeyError.http(let status, _): "La caméra ne répond pas (HTTP \(status))"
        case HomeyError.invalidResponse: "Réponse inattendue de Homey"
        default: "Homey injoignable"
        }
    }

    private static func jsString(_ text: String) -> String {
        (try? String(decoding: JSONEncoder().encode(text), as: UTF8.self)) ?? "\"\""
    }

    @MainActor
    private final class Bridge: NSObject, WKScriptMessageHandler {
        weak var session: CameraSession?
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            session?.receive(body)
        }
    }

    /// Page du lecteur.
    /// - Pas de serveur STUN : la sonde a montré que la connexion s'établit sans (candidats peer-reflexive),
    ///   et Lucarne n'a ainsi aucun tiers à contacter.
    /// - Une connexion est préparée à l'avance (offre et collecte ICE faites) ; elle sert au prochain démarrage
    ///   si elle a moins de 10 minutes.
    /// - À l'arrêt, la dernière image est copiée dans un canvas, sous la vidéo : elle reste visible pendant
    ///   la connexion suivante. Elle ne quitte pas la mémoire.
    private static let page = """
    <!doctype html><html><head><meta charset="utf-8"><style>
    html, body { margin: 0; height: 100%; background: #000; overflow: hidden; }
    canvas, video { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: contain; display: block; }
    canvas { visibility: hidden; }
    video { background: transparent; }
    </style></head><body><canvas id="c"></canvas><video id="v" autoplay muted playsinline></video><script>
    const post = m => webkit.messageHandlers.camera.postMessage(m);
    const v = document.getElementById('v');
    const c = document.getElementById('c');
    const MAX_AGE = 10 * 60 * 1000;
    let pc = null, prepared = null, watch = null, lastTime = 0, still = 0, prepareTimer = null;

    function build(dataChannel) {
      const p = new RTCPeerConnection();
      // Ordre attendu par les caméras Nest : audio, vidéo, puis canal de données.
      p.addTransceiver('audio', { direction: 'recvonly' });
      p.addTransceiver('video', { direction: 'recvonly' });
      if (dataChannel) p.createDataChannel('dataSendChannel');
      p.ontrack = e => {
        if (pc !== p) return;
        post({ type: 'mark', label: 'piste ' + e.track.kind });
        const stream = e.streams[0];
        if (stream) { if (v.srcObject !== stream) v.srcObject = stream; }
        else { if (!v.srcObject) v.srcObject = new MediaStream(); v.srcObject.addTrack(e.track); }
      };
      p.onconnectionstatechange = () => {
        if (pc !== p) return;
        post({ type: 'state', value: p.connectionState });
        if (p.connectionState === 'connected') probe(p);
      };
      return p;
    }

    // Mesure (journal) : premiers paquets vidéo, première image décodée, demandes d'image clé envoyées.
    async function probe(p) {
      let packets = false;
      for (let i = 0; i < 60 && pc === p; i++) {
        const report = await p.getStats();
        let video = null;
        report.forEach(s => { if (s.type === 'inbound-rtp' && s.kind === 'video') video = s; });
        if (video) {
          if (!packets && video.packetsReceived > 0) { packets = true; post({ type: 'mark', label: 'paquets vidéo' }); }
          if (video.framesDecoded > 0) {
            post({ type: 'mark', label: 'décodée (pli ' + (video.pliCount || 0) + ', fir ' + (video.firCount || 0)
              + ', clés ' + (video.keyFramesDecoded || 0) + ', reçues ' + (video.framesReceived || 0) + ')' });
            return;
          }
        }
        await new Promise(r => setTimeout(r, 100));
      }
    }

    async function offer(p) {
      await p.setLocalDescription(await p.createOffer());
      await new Promise(resolve => {
        if (p.iceGatheringState === 'complete') return resolve();
        const timer = setTimeout(resolve, 3000);
        p.onicegatheringstatechange = () => {
          if (p.iceGatheringState === 'complete') { clearTimeout(timer); resolve(); }
        };
      });
      return p.localDescription.sdp;
    }

    // Prépare la prochaine connexion (et la renouvelle avant qu'elle ne soit trop vieille).
    function prepare(dataChannel) {
      clearTimeout(prepareTimer);
      if (pc) return;
      if (prepared) { prepared.p.close(); prepared = null; }
      const p = build(dataChannel);
      const entry = { p, at: Date.now() };
      entry.sdp = offer(p).catch(() => null);
      prepared = entry;
      prepareTimer = setTimeout(() => prepare(dataChannel), MAX_AGE - 60 * 1000);
    }

    function keepFrame() {
      if (!pc || !v.videoWidth || v.readyState < 2) return;
      c.width = v.videoWidth; c.height = v.videoHeight;
      c.getContext('2d').drawImage(v, 0, 0);
      c.style.visibility = 'visible';
      post({ type: 'frame' });
    }

    function reset() {
      keepFrame();
      if (watch) { clearInterval(watch); watch = null; }
      if (pc) { pc.close(); pc = null; }
      v.srcObject = null;
    }

    async function start(dataChannel, muted) {
      reset();
      clearTimeout(prepareTimer);
      v.muted = muted;
      let entry = prepared;
      prepared = null;
      if (entry && Date.now() - entry.at > MAX_AGE) { entry.p.close(); entry = null; }
      const mine = entry ? entry.p : build(dataChannel);
      pc = mine;
      try {
        const sdp = entry ? await entry.sdp : await offer(mine);
        if (!sdp) throw new Error('offre vide');
        if (pc === mine) { post({ type: 'offer', sdp, prepared: !!entry }); watchFirstFrame(); }
      } catch (e) {
        if (pc === mine) post({ type: 'error', text: 'offre : ' + e });
      }
    }

    async function applyAnswer(sdp) {
      const mine = pc;
      if (!mine) return;
      try { await mine.setRemoteDescription({ type: 'answer', sdp }); }
      catch (e) { if (pc === mine) post({ type: 'error', text: 'réponse : ' + e }); }
    }

    function stop(dataChannel) {
      reset();
      prepareTimer = setTimeout(() => prepare(dataChannel), 1500);
    }
    function setMuted(muted) { v.muted = muted; }

    // Image figée 6 s alors que la lecture a commencé : le flux est terminé (expiration côté caméra).
    v.onplaying = () => {
      post({ type: 'playing' });
      lastTime = v.currentTime; still = 0;
      if (watch) return;
      watch = setInterval(() => {
        if (v.currentTime !== lastTime) { lastTime = v.currentTime; still = 0; return; }
        if (++still >= 4) { clearInterval(watch); watch = null; post({ type: 'stalled' }); }
      }, 1500);
    };
    const size = () => { if (v.videoWidth && v.videoHeight) post({ type: 'size', w: v.videoWidth, h: v.videoHeight }); };
    v.onloadedmetadata = () => { post({ type: 'mark', label: 'métadonnées' }); size(); };
    // Première image réellement présentée (souvent avant l'événement « playing »).
    function watchFirstFrame() {
      if (v.requestVideoFrameCallback) v.requestVideoFrameCallback(() => post({ type: 'mark', label: '1re image' }));
    }
    v.onresize = size;
    post({ type: 'ready' });
    </script></body></html>
    """
}

/// La vidéo ne prend aucun événement : clics et molette vont à SwiftUI (boutons, défilement du panneau).
private final class CameraWebView: WKWebView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Place la WKWebView de la session dans la carte, et signale quand elle devient visible ou non
/// (ouverture et fermeture du panneau, changement de dashboard).
struct CameraVideoView: NSViewRepresentable {
    let session: CameraSession
    let autoplay: Bool

    func makeNSView(context: Context) -> CameraHostView {
        let host = CameraHostView()
        host.wantsLayer = true
        host.layer?.cornerRadius = 9
        host.layer?.masksToBounds = true
        host.layer?.backgroundColor = NSColor.black.cgColor
        attach(to: host)
        return host
    }

    func updateNSView(_ host: CameraHostView, context: Context) {
        attach(to: host)
    }

    private func attach(to host: CameraHostView) {
        let session = session
        let autoplay = autoplay
        host.onVisibility = { visible, host in session.visibilityChanged(visible, host: host, autoplay: autoplay) }
        guard session.webView.superview !== host else { return }
        session.webView.removeFromSuperview()
        session.webView.frame = host.bounds
        session.webView.autoresizingMask = [.width, .height]
        host.addSubview(session.webView)
        session.host = host
        // Nouvelle session sur une carte déjà à l'écran (widget passé à une autre caméra) : la vue ne signalera
        // pas de changement de visibilité, on transmet donc l'état actuel.
        if host.isShown { session.visibilityChanged(true, host: host, autoplay: autoplay) }
    }
}

final class CameraHostView: NSView {
    fileprivate var onVisibility: (@MainActor (Bool, CameraHostView) -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var lastVisible: Bool?

    /// Part minimale de la carte qui doit être à l'écran pour lancer le direct.
    private static let minimumVisibleFraction: CGFloat = 0.25

    /// La carte est à l'écran (panneau ouvert, fenêtre non masquée, assez visible dans la zone de défilement).
    var isShown: Bool { lastVisible == true }

    /// Dans une fenêtre, mais fenêtre cachée ou masquée (panneau fermé).
    var isWindowHidden: Bool {
        guard let window else { return false }
        return !(window.isVisible && window.occlusionState.contains(.visible))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        if let window {
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.willCloseNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] note in
                    let closing = note.name == NSWindow.willCloseNotification
                    MainActor.assumeIsolated { self?.report(force: closing ? false : nil) }
                })
            }
            // Défilement du panneau : une carte sortie de la zone visible s'arrête, une carte qui y entre démarre.
            if let clip = enclosingScrollView?.contentView {
                clip.postsBoundsChangedNotifications = true
                observers.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.report() }
                })
            }
        }
        report()
    }

    // La carte bouge dans le panneau (cartes au-dessus qui changent de taille, changement de colonne…).
    override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin)
        report()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        report()
    }

    private var pendingHide: Task<Void, Never>?

    /// `force` impose l'état (fermeture de fenêtre) au lieu de le lire.
    /// Une carte qui sort de la zone visible, fenêtre ouverte, n'est signalée qu'une fois la sortie confirmée :
    /// pendant un rafraîchissement, la mise en page la fait passer un instant hors de vue.
    func report(force: Bool? = nil) {
        let visible = force ?? measuredVisible
        if force == nil, !visible, lastVisible == true, window != nil, !isWindowHidden {
            guard pendingHide == nil else { return }
            pendingHide = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, !Task.isCancelled else { return }
                self.pendingHide = nil
                self.apply(self.measuredVisible)
            }
            return
        }
        pendingHide?.cancel()
        pendingHide = nil
        apply(visible)
    }

    private var measuredVisible: Bool {
        window != nil && !isWindowHidden && visibleFraction >= Self.minimumVisibleFraction
    }

    private func apply(_ visible: Bool) {
        guard visible != lastVisible else { return }
        videoLog.debug("visibilité \(visible) (fenêtre \(self.window != nil), cachée \(self.isWindowHidden), part visible \(Double(self.visibleFraction)))")
        lastVisible = visible
        onVisibility?(visible, self)
    }

    /// Part de la carte non rognée par la zone de défilement (et les autres vues qui la contiennent).
    private var visibleFraction: CGFloat {
        let area = bounds.width * bounds.height
        guard area > 0 else { return 0 }
        let shown = visibleRect
        return shown.width * shown.height / area
    }
}

/// Clic sur l'icône de Lucarne dans la barre des menus : prévient les caméras avant même que le panneau s'affiche.
@MainActor
enum PanelOpenSignal {
    private static var monitor: Any?

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated {
                if let window = event.window, String(describing: type(of: window)).contains("NSStatusBarWindow") {
                    CameraSession.panelWillOpen(trigger: "clic")
                }
            }
            return event
        }
    }
}
