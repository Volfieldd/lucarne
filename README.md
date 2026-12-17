# Lucarne

Ton dashboard Homey, dans la barre de menus du Mac.

Lucarne lit les Dashboards que tu as construits dans l'app mobile Homey et les affiche sous forme de tuiles natives : lumières, thermostats, consommation, flows, ambiances, météo, notifications, widgets d'apps. S'il n'y a aucun dashboard, il affiche tes appareils favoris. Il se connecte en local, avec une clé API, à une Homey Pro (2023), une Pro mini ou une Homey Self-Hosted Server. Il ne collecte aucune donnée.

<p>
  <img src="docs/images/demo-maison.png" width="300" alt="Le dashboard « Maison » du mode démo : météo, salon à 20,6°, consommation, lampadaire, appareils favoris, ambiances, flows">
  <img src="docs/images/demo-energie.png" width="300" alt="Le dashboard « Énergie et chauffage » du mode démo">
</p>

*Captures du mode démo, une maison fictive.*

- **Aide et questions fréquentes :** [volfieldd.github.io/lucarne/support.html](https://volfieldd.github.io/lucarne/support.html)
- **Signaler un problème ou proposer une idée :** [ouvrir un ticket](https://github.com/Volfieldd/lucarne/issues/new/choose). Ne colle jamais ta clé API.
- **Confidentialité :** [volfieldd.github.io/lucarne/confidentialite.html](https://volfieldd.github.io/lucarne/confidentialite.html)

*Lucarne n'est ni développé ni soutenu par Athom. Homey est une marque d'Athom B.V.*

---

## Développer

Cadrage et étude comparative : [docs/cadrage.md](docs/cadrage.md).

## Prérequis

- macOS 14 Sonoma ou plus récent, Xcode 16 ou plus récent (Swift 6)
- Une clé API Homey, à créer dans la web app : Réglages → API Keys

## Lancer

```bash
./scripts/build-app.sh --open      # compile et ouvre build/Lucarne.app
```

Au premier lancement, clique sur l'icône 🏠 dans la barre de menus, puis saisis l'adresse de la Homey et la clé. La clé est enregistrée dans le Trousseau.

En développement, les variables d'environnement passent avant le Trousseau :

```bash
HOMEY=http://10.0.0.2:4859 HOMEY_API_KEY=… swift run Lucarne
```

`LUCARNE_PREVIEW=1` ouvre aussi le panneau dans une fenêtre ordinaire, pratique pour les captures.

## Développer sans toucher à la Homey

```bash
./scripts/probe-homey.sh           # enregistre les réponses de ta Homey dans probe-output/ (non versionné)
python3 scripts/mock-homey.py      # les rejoue sur http://127.0.0.1:8765
HOMEY=http://127.0.0.1:8765 HOMEY_API_KEY=dev LUCARNE_PREVIEW=1 swift run Lucarne
```

## Tests

```bash
swift test
```

Les tests tournent sur des données fictives (`Tests/HomeyKitTests/Fixtures`). Si `probe-output/` existe, un test supplémentaire décode aussi tes réponses réelles.

## Structure

| Dossier | Rôle |
|---|---|
| `Sources/HomeyKit` | Client de la Web API locale : modèles, REST, résolution des widgets (`HomeySnapshot`) |
| `Sources/Lucarne` | App SwiftUI : `MenuBarExtra`, cartes, hôte des widgets d'apps (`WidgetWebView`), connexion, réglages |
| `scripts/` | Sonde de l'API, faux serveur Homey, fabrication du `.app` |

## Mac App Store

`Lucarne.xcodeproj` (schéma « Lucarne App Store ») construit l'app sandboxée pour l'App Store, à partir des mêmes sources. Détails et étapes de publication : [docs/publication.md](docs/publication.md).

## Mode démo

« Essayer sans Homey », sur l'écran de connexion, ouvre une maison fictive (`Sources/HomeyKit/DemoHomey.swift`) : deux dashboards, des actions qui modifient l'état en mémoire. En développement : `open --env LUCARNE_DEMO=1 build/Lucarne.app` (sans toucher aux réglages enregistrés).

## Démarrage et raccourci

Dans les réglages : ouverture à l'ouverture de session (SMAppService) et raccourci global Contrôle + Option + H qui ouvre ou ferme le panneau depuis n'importe quelle app (RegisterEventHotKey, sans autorisation d'accessibilité).

## Signature

`scripts/build-app.sh` signe avec le premier certificat « Developer ID Application » ou « Apple Development » du trousseau (ou `LUCARNE_SIGN_IDENTITY`), sinon ad hoc. Avec un vrai certificat, la signature ne change pas d'une compilation à l'autre : macOS ne redemande plus l'accès à la clé rangée dans le Trousseau.

## Diagnostic

`open --env LUCARNE_DIAG=1 build/Lucarne.app` note dans le journal (catégorie `diagnostic`) la structure des widgets inconnus et des routes en lecture seule dont ils dépendent, sans les textes. C'est ainsi qu'ont été relevés les formats des widgets ci-dessous.

## Plusieurs dashboards

Le titre du panneau ouvre la liste des dashboards. On passe de l'un à l'autre avec les points sous l'en-tête, ⌘1…⌘9, les flèches ← → ou un balayage horizontal à deux doigts. Les réglages permettent d'en masquer. Le dernier affiché est retenu.

Pour tester sans en créer sur sa Homey : `MOCK_DEMO_DASHBOARDS=1 python3 scripts/mock-homey.py` ajoute deux dashboards fictifs. Avec `LUCARNE_PREVIEW_CYCLE=4`, l'aperçu passe tout seul au dashboard suivant toutes les 4 s (pour vérifier la taille du panneau).

## Widgets pris en charge

Style Centre de contrôle : modules gris sans ombre, couleur réservée à ce qui est actif. Les petits widgets (thermostat, énergie, courbe) vont par deux ; les listes et les widgets d'apps prennent toute la largeur.

| Widget Homey | Rendu |
|---|---|
| Thermostat | Température mesurée et consigne ; au survol, − / + et préréglages éco / confort / chaud |
| Lumières d'une zone | Pastilles sur deux colonnes (un clic allume ou éteint), « 2 sur 8 », « Tout éteindre » |
| Énergie | Puissance instantanée, consommation ou injection (aussi dans la barre de menus) |
| Appareils d'une zone | Pastilles sur deux colonnes : icône, nom, valeur principale ; un clic bascule les appareils qui ont un interrupteur. Filtre de classes du widget respecté |
| Courbe Insights | Valeur actuelle et petite courbe (min / max au survol) |
| Piles faibles | Badge dans l'en-tête, liste au clic ; rien quand tout va bien |
| Appareils favoris, liste d'appareils | Même grille de pastilles que « appareils d'une zone » |
| Flows (favoris, liste) | Un bouton par flow ; un clic le lance (✓ ou ✗ pendant un instant) |
| Ambiances (favorites, d'une zone, liste) | Un bouton par ambiance ; un clic l'active |
| Enceinte (grande, petite) | Pochette, titre, artiste ; lecture / pause, suivant (et précédent, volume en grand format) |
| Lumière, groupe de lumières | Interrupteur et variateur ; groupe en pastilles avec « Tout allumer » |
| Variables | Nom et valeur ; les variables oui / non se basculent |
| Prix dynamiques de l'électricité | Prix actuel et barres de la journée, du moins cher (vert) au plus cher (orange) |
| Piles (liste) | Niveau de chaque appareil choisi |
| Météo, prévisions | Température et ciel ; prévisions sur 6 jours |
| Capteurs | Valeur de chaque capteur choisi |
| Présence | Avatars, à la maison / absent / endormi |
| Notifications (petite, grande) | Les 3 ou 8 dernières |
| Page web | La page, dans le panneau |
| Note | Le texte de la note |
| Contrôles de zone | Lumières (un clic bascule), activité, enceintes, énergie, climat, piles |
| Raccourcis de dashboards | Un bouton par dashboard |
| Caméra | Le direct (WebRTC), sur toute la largeur ; son coupé par défaut, bouton d'arrêt (voir ci-dessous) |
| Widget d'app tierce | La vraie page du widget, dans une WKWebView (voir ci-dessous) |

### Caméras

Le direct passe par WebRTC, dans une WKWebView (`CameraPlayer.swift`), sans bibliothèque :

1. la page crée une `RTCPeerConnection` en réception seule (audio, vidéo, puis canal de données si `videoObj.options.dataChannel`) et attend la fin de la collecte ICE ;
2. Lucarne poste l'offre à `POST /api/manager/videos/video/<videoObj.id>/offer` (`{ "offer": "<SDP>" }`) avec la clé API, et rend `answerSdp` à la page ;
3. si la réponse contient un `streamId`, keep-alive toutes les minutes (`…/keep-alive`). Les sonnettes Nest sur batterie le refusent.

Pour gagner du temps : les sessions sont créées dès le chargement des dashboards, avec une offre WebRTC préparée à l'avance. Le direct démarre dès le clic sur l'icône de la barre des menus (ou Contrôle + Option + H) si la caméra était à l'écran à la dernière fermeture. La dernière image, gardée en mémoire, reste affichée pendant la connexion. Comptez environ 4 s jusqu'à l'image avec la sonnette Nest : 1,1 à 1,7 s de réponse de Google, 0,3 s de connexion, puis 2,1 à 2,5 s pour que la sonnette réveille sa caméra et envoie sa première image complète. Lucarne n'y ajoute qu'une dizaine de millisecondes.

Le flux ne tourne que lorsque la carte est réellement visible : panneau ouvert, fenêtre non masquée, et au moins un quart de la carte dans la zone de défilement (une caméra en bas d'un long dashboard démarre quand on y descend et s'arrête quand on remonte). Chaque carte a son propre lecteur : la même caméra peut figurer deux fois à l'écran. Il s'arrête à la fermeture et au bout de 5 minutes, avec un bouton « Reprendre ». Le lancement automatique suit le réglage `autoplay` du widget. Il n'y a pas de serveur STUN : la connexion s'établit sans.

Pour tester : `LUCARNE_PREVIEW_ONLY=device_camera_live` n'affiche que les caméras, `LUCARNE_CAMERA_MAX=15` coupe le direct au bout de 15 s, `LUCARNE_PREVIEW_FLOAT=1` garde l'aperçu au premier plan (une fenêtre masquée ne lance pas les caméras), `LUCARNE_PREVIEW_SCROLL=7` fait défiler l'aperçu d'un écran toutes les 7 s, et `LUCARNE_PREVIEW_CYCLE=8` fait apparaître et disparaître la carte toutes les 8 s. Chaque connexion note ses étapes dans le journal (offre, réponse, connecté, paquets vidéo, image, en ms). Journal : catégorie `video`. Étude et mesures : [docs/etude-webrtc.md](docs/etude-webrtc.md).

### Temps réel

Lucarne suit les changements comme la web app de Homey (protocole relevé sur Homey 13.6, non documenté) :

1. websocket `/socket.io/?EIO=3&transport=websocket` (Socket.IO v2, sans long polling) ;
2. `handshakeClient` avec la clé API et l'identifiant de la Homey (en-tête `X-Homey-ID` de `/api/manager/system/ping`), qui renvoie un namespace ;
3. `subscribe` sur chaque émetteur affiché : `homey:device:<id>` (événement `capability`) et `homey:app:<appId>` (événements des widgets d'apps).

Le code est dans `HomeyRealtime` et `SocketIOPacket`. En cas de coupure, Lucarne se reconnecte et relit tout. Tant que le flux est établi, le sondage passe de 30 s à 5 min.

### Widgets d'apps

Homey sert la page d'un widget à `/app/<appId>/widgets/<widgetId>/index.html?widgetInstanceId=<id>`, sans authentification. Cette page charge `/js/crossframe.js` et `/widgets/js/homey.widgets.js`, puis dialogue avec son hôte par `postMessage` (protocole CrossFrame : `CF2_MESSAGE` + JSON encodé en hexadécimal).

Lucarne joue le rôle de l'hôte (`WidgetWebView`) :
- il répond à `getInitialData` (réglages, appareils, traductions, langue, mode sombre) ;
- il applique `ready` / `setHeight` à la hauteur de la carte ;
- il relaie `api` vers `/api/app/<appId>/widget/<widgetId>/api<chemin>`, avec la clé API ;
- il gère `popup` et le retour haptique ;
- il émet un `touchend` à chaque clic : `Homey.hapticFeedback()` lève une exception sans geste tactile récent, ce qui bloquait les boutons des widgets à la souris ;
- la molette fait défiler le panneau, pas le widget.
- la page reste en mémoire quand on change de dashboard (pas de rechargement au retour), et reste abonnée aux événements de son app.

Journal de diagnostic (appels d'API des widgets, erreurs JS) :

```bash
/usr/bin/log show --last 10m --predicate 'subsystem == "app.lucarne.mac"'
```

La page d'un widget s'inspecte aussi dans Safari › Développement › Lucarne.

Les événements temps réel de l'app (`Homey.on`) sont relayés au widget (voir « Temps réel »).

Ces routes ne sont pas documentées par Athom. Elles ont été relevées sur Homey 13.6 (Self-Hosted Server).

Pour développer sans clé, le faux serveur peut relayer les pages publiques des widgets depuis la vraie Homey :

```bash
MOCK_UPSTREAM=http://10.0.0.2:4859 python3 scripts/mock-homey.py
```
