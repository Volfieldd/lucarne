# Étude : la vidéo en direct (WebRTC) dans Lucarne

*17 décembre 2026. Sonde passée le même jour sur la vraie sonnette (« Résultats de la sonde »), puis intégration (« Intégration »).*

## En bref

C'est **faisable, et c'est maintenant vérifié** : la sonde affiche le direct de la sonnette dans une WKWebView de Lucarne en 3,3 s. Il faut compter **1,5 à 2 jours** pour l'intégrer proprement à la carte. On peut se passer de bibliothèque WebRTC native : la WKWebView de macOS sait déjà recevoir un flux WebRTC, et Lucarne en héberge déjà une pour les widgets d'apps. Côté Homey, la négociation ne demande que **deux routes REST**. Elles sont décrites dans la spec publique du paquet npm `homey-api`.

## Ce que Homey expose

### Routes (spec `HomeyAPIV3Local.json` de `homey-api` 3.21.3, `ManagerVideos`)

| Opération | Route | Corps | Portée |
|---|---|---|---|
| `getVideos` | `GET /api/manager/videos/video` | — | `homey.device.readonly` |
| `videoOffer` | `POST /api/manager/videos/video/:id/offer` | `{ "offer": "<SDP>" }` | `homey.device.readonly` |
| `videoKeepAlive` | `POST /api/manager/videos/video/:id/keep-alive` | `{ "streamId": "…" }` | `homey.device.readonly` |
| `getVideoUrl` | `GET /api/manager/videos/video/:id/video-url` | — | `homey.device.readonly` |

`ManagerVideos` est marqué `private` dans la spec, comme d'autres routes que Lucarne utilise déjà. Le format de la réponse à `offer` n'y figure pas. D'après le SDK des apps, l'app répond `{ answerSdp, streamId? }`, et Homey renvoie très probablement la même chose : **à vérifier par une sonde**.

### Ce qui se passe derrière

- **Caméra WebRTC native** (`createVideoWebRTC`) : l'app Homey reçoit l'offre SDP et la transmet au service de la caméra, qui produit la réponse. Homey ne fait que relayer la négociation. Le flux vidéo va directement de la caméra (ou de son cloud) au client.
- **Autres caméras (RTSP, HLS, RTMP, DASH)** : depuis la 12.12.0, Homey les convertit en WebRTC avec un go2rtc intégré, sans transcodage. Le client utilise la même route `offer`.
- `options.dataChannel` (vrai par défaut) indique si l'offre doit contenir un canal de données. Certaines caméras l'exigent, d'autres le refusent.
- Le keep-alive sert aux caméras qui coupent le flux au bout de quelques minutes. La fréquence n'est pas documentée.

### Chez toi (journal `LUCARNE_DIAG`, 17/12)

- Widget `device_camera_live` « Sonnette », données `{ autoplay: true, deviceId, deviceVideoId: "main" }`.
- L'appareil porte `videos: [{ id: "main", type: "camera", videoObj: { id: <uuid>, type: "webrtc", options: { dataChannel: true }, ownerUri: "homey:app:com.google.nest" } }]`.
- Il n'a **aucune image fixe** (`images = []`).

C'est donc une **sonnette Google Nest**, en WebRTC natif, avec canal de données. Ce que l'on sait de l'API Nest (SDM) :

- l'offre doit contenir, dans cet ordre, audio, vidéo, puis le canal de données ;
- la réponse arrive d'un bloc, avec ses candidats ICE (pas de *trickle*) ;
- un flux expire après environ 5 minutes s'il n'est pas prolongé, d'où le keep-alive ;
- les codecs sont H.264 et Opus, que WebKit lit sans difficulté.

Le flux vient des serveurs de Google : il ne passe ni par l'Unraid ni par go2rtc. Le bug go2rtc 1.9.13 signalé sur les Self-Hosted Server ne te concerne donc pas pour cette caméra.

La route d'offre prend `videoObj.id` (l'uuid), pas `"main"` : la sonde l'a confirmé.

## Options

| | A. WKWebView (recommandé) | B. libwebrtc natif | C. Sans WebRTC (`video-url` + AVPlayer) |
|---|---|---|---|
| Principe | Petite page HTML locale : `RTCPeerConnection` en réception seule, avec `<video>` | Framework WebRTC de Google (paquet SPM binaire), rendu Metal | URL directe lue par AVFoundation |
| Taille ajoutée | 0 | +20 à 30 Mo par architecture (l'app pèse quelques Mo) | 0 |
| Code | ~350 lignes | ~600 lignes, API Objective-C verbeuse | ~100 lignes |
| Couvre la Nest | Oui | Oui | **Non** (pas d'URL pour une caméra WebRTC) |
| Couvre RTSP / HLS | Oui, via le go2rtc de Homey | Oui | HLS seulement ; RTSP demanderait VLCKit ou ffmpeg |
| Risques | H.265 incertain dans WebRTC sous WebKit (caméras RTSP H.265 non transcodées) | Maintenance du binaire, signature, H.265 absent | Réseau local seulement, couverture partielle |

**B** n'apporte rien de plus que **A** pour un coût bien supérieur. **C** ne règle pas ton cas. Reste **A**.

## Le plan A en détail

1. **HomeyKit** (~40 lignes) : `videoOffer(videoId:sdp:) -> (answer, streamId?)` et `videoKeepAlive(videoId:streamId:)`, plus le décodage de `Device.videos` (`id`, `videoObj.id`, `type`, `options.dataChannel`).
2. **Page de lecture** (~70 lignes de HTML et JS, embarquées comme `widgetFrameScript`) :
   - `addTransceiver('audio', recvonly)`, puis `addTransceiver('video', recvonly)`, puis `createDataChannel(…)` si `dataChannel` ;
   - `createOffer`, puis attente de `iceGatheringState === 'complete'` (offre non-trickle), puis envoi du SDP à Swift par `messageHandler` ;
   - `setRemoteDescription(answer)`, puis `<video autoplay muted playsinline>` ;
   - remontée des états (`connecting`, `connected`, `failed`) vers la carte.
3. **Hôte Swift** (`CameraWebView`, ~150 lignes) : il appelle la route `offer` avec la clé API, que le JS ne voit jamais, et relance le keep-alive (toutes les 60 s environ, à ajuster si Homey publie une fréquence). Il ne passe **pas** par le cache des widgets : le flux doit s'arrêter dès qu'il n'est plus visible.
4. **Cycle de vie** (~30 lignes) : le flux démarre à l'ouverture du panneau, ou au clic si `autoplay` est faux. Il s'arrête (`pc.close()`) quand le panneau se ferme ou qu'on change de dashboard. Une sonnette laissée ouverte dans la barre de menus ne doit pas consommer de bande passante ni de quota Google.
5. **Carte** (~60 lignes) : format 16:9 sur toute la largeur, « Connexion… », erreur, bouton son (muet par défaut), reprise après expiration.
6. **Faux serveur** (~20 lignes) : `mock-homey.py` relaie `offer` et `keep-alive` vers `MOCK_UPSTREAM`.

## Résultats de la sonde (17/12/2026)

La sonde était un mode de diagnostic temporaire (`LUCARNE_PROBE_VIDEO=1`), retiré une fois l'intégration faite. Elle a fait deux passages de 30 s, avec puis sans STUN.

| Question | Réponse constatée |
|---|---|
| Identifiant attendu par `offer` | **`videoObj.id`** (l'uuid), accepté du premier coup |
| Réponse de `offer` | **`{ answerSdp: "<SDP>", streamId: "…" }`** en 1,35 s, soit le format du SDK des apps tel quel |
| Liste des vidéos | `GET /api/manager/videos/video` → `{ <uuid>: { id, type: "webrtc", options: { dataChannel: true }, ownerUri } }` |
| Portée de la clé API | Suffisante : aucun 401 ni 403 |
| Offre de WebKit | audio recvonly, vidéo recvonly, canal de données, dans cet ordre : Google l'accepte telle quelle |
| Réponse de Google | `a=ice-lite`, candidats UDP, TCP et SSLTCP inclus, `setup:passive` ; codecs **H.264** et **Opus** |
| Mode ICE | Collecte complète avant l'envoi (1,1 s avec STUN, 1,2 s sans) ; pas besoin de *trickle* |
| Établissement | ICE connecté à 2,1–2,7 s ; **image à 3,3 s** après le début ; canal de données ouvert |
| Flux | H.264 en portrait 3:4, de 384×512 à 960×1280 selon le débit ; environ 27 images/s ; audio Opus |
| STUN | **Inutile** : sans STUN, la connexion passe par des candidats *peer-reflexive* et elle est même un peu plus rapide. Lucarne n'a donc pas à contacter de serveur STUN. |
| Keep-alive | **Refusé par Google** pour cette sonnette : `ExtendWebRtcStream is not supported for battery-powered doorbell` (HTTP 500 relayé par Homey) |

### Ce que ça change pour la conception

- **Sonnette sur batterie** : le flux ne se prolonge pas. Il durera ce que Google accorde (environ 5 minutes), puis il faudra une nouvelle offre. La carte doit donc afficher « Reprendre » à l'expiration, plutôt que relancer en boucle, ce qui viderait la batterie de la sonnette.
- Le keep-alive reste utile pour les autres caméras. Il faut tolérer son échec sans couper le flux.
- La résolution varie pendant la lecture. La carte doit garder un cadre 3:4 fixe (`object-fit: contain`) pour ne pas sauter.
- La sandbox n'est **pas** testée : l'app n'est pas encore sandboxée (voir `docs/publication.md`). C'est à revérifier au moment de la publication.

## Intégration (17/12/2026)

- `HomeyKit` : `Device.videos` (`DeviceVideo`, avec `streamVideoId` et `wantsDataChannel`), `HomeyClient.videoOffer` → `VideoAnswer { sdp, streamId }`, `videoKeepAlive`. Des tests couvrent le décodage.
- `CameraPlayer.swift` :
  - `CameraSession` : une par vidéo, avec une WKWebView et une page locale. États : à l'arrêt, connexion, lecture, terminé, erreur. Délai de connexion de 20 s, limite de 5 min, keep-alive.
  - `CameraVideoView` : la vue AppKit suit la visibilité réelle de sa fenêtre (occlusion) ; la WKWebView laisse passer clics et molette.
- `CameraPlayerCard` : cadre au format de l'image (retenu par vidéo), 320 pt de haut au plus ; son et arrêt dans l'en-tête ; boutons « Voir le direct », « Reprendre », « Réessayer ».
- Mesuré dans la fenêtre d'aperçu : première image en 4,8 s, entre l'apparition de la carte et l'image (contre 3,3 s pour la sonde, qui partait d'une page déjà chargée).
- La fin du direct côté caméra est détectée de deux façons : la connexion passe à `failed` ou reste `disconnected` plus de 5 s, ou l'image reste figée 6 s. Ce mécanisme n'a pas encore été observé sur une vraie expiration Nest, car la limite de 5 min de Lucarne tombe avant.

## Réactivité (17/12/2026)

Mesures dans la fenêtre d'aperçu, avec une offre préparée à l'avance (ms depuis le démarrage) :

| Étape | Mesures | Commentaire |
|---|---|---|
| Offre | 7 à 9 | Préparée à l'avance (sans préparation : 630 à 760) |
| Réponse de Google via Homey | 1 100 à 1 700 | Incompressible |
| Connexion (ICE, DTLS) | +300 | |
| Premiers paquets vidéo | +2 à +7 | Arrivent aussitôt connectés |
| Première image | 3 700 à 4 100 | 2,1 à 2,5 s après la connexion : la sonnette réveille sa caméra. WebKit ne réclame aucune image clé (0 PLI, 0 FIR) ; une seule image clé est décodée, à la première image |

Ce qui a été fait :
- **Préchauffage** : les sessions sont créées dès le chargement des dashboards ; la page garde une connexion préparée (offre et collecte ICE), renouvelée toutes les 9 minutes.
- **Démarrage au clic** : un moniteur d'événements repère le clic sur l'icône de la barre des menus, et le raccourci Contrôle + Option + H passe par le même chemin. Les caméras qui étaient à l'écran à la dernière fermeture démarrent avant que le panneau ne s'affiche. Si la carte n'est pas visible 3 s plus tard (autre dashboard, autre colonne), le direct s'arrête et ce démarrage anticipé n'est plus retenté.
- **Dernière image** : copiée dans un canvas à l'arrêt, affichée sous la vidéo avec son heure pendant la connexion suivante. Elle reste en mémoire, rien n'est écrit sur le disque.

Écart : la carte attendait 2,2 s de plus que prévu dans un des essais. Ce n'était pas le lecteur : la fenêtre d'aperçu était masquée par une autre app, et le lecteur attendait à juste titre qu'elle redevienne visible.

## Hors périmètre, pour plus tard

- Instantané au repos (`setCameraImage`). Ta sonnette n'en fournit pas, mais d'autres caméras oui. Lucarne sait déjà afficher les images d'appareil (pochettes) : c'est presque gratuit.
- Parler dans la sonnette (micro, `sendrecv`) : il faudrait l'autorisation micro et une entrée dans `Info.plist`.
- Notification « on sonne » avec ouverture du flux : c'est un événement temps réel à suivre, un chantier séparé.
- Accès distant par le cloud Athom : Lucarne est local. Pour la Nest, le média ne dépendrait de toute façon pas de Homey.

## Sources

- Spec `HomeyAPIV3Local.json` du paquet npm [`homey-api`](https://www.npmjs.com/package/homey-api) (3.21.3), section `ManagerVideos`
- [Homey Apps SDK : Videos](https://apps.developer.homey.app/advanced/videos), [VideoWebRTC](https://apps-sdk-v3.developer.homey.app/VideoWebRTC.html), [ManagerVideos](https://apps-sdk-v3.developer.homey.app/ManagerVideos.html)
- [Annonce Athom : streaming caméra dans la web app](https://homey.app/en-br/news/camera-streaming-now-available-in-the-homey-web-app/)
- [Forum Homey : « WebRTC - not working? »](https://community.homey.app/t/webrtc-not-working/151754) (go2rtc sur Self-Hosted Server)
- Journal `LUCARNE_DIAG` du 17/12/2026 (structure des widgets et des appareils, sans texte)
