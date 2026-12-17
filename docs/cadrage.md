# Cadrage : app Mac de barre de menus pour Homey

*Version 0.1, 16 décembre 2026*

## 1. Avis rapide

L'idée tient la route, à une condition : **ne pas refaire HomeBar en plus simple, mais faire autre chose**. Le marché Homey sur Mac est minuscule, et il est déjà occupé par une app active (HomeBar, v3 sortie en décembre 2026). Ce qui manque n'est pas une app de plus avec toutes les fonctions. C'est une app **sobre, qui reprend le Dashboard que l'utilisateur a déjà construit dans Homey**, au lieu de lui imposer une arborescence étage > pièce > appareil à trier.

Positionnement proposé :

> « Ton dashboard Homey, dans ta barre de menus. Rien de plus. »

## 2. État des lieux (décembre 2026)

### 2.1 Concurrents directs (Homey sur ordinateur)

| App | Plateforme | Modèle | Connexion | Points forts | Points faibles |
|---|---|---|---|---|---|
| **HomeBar for Homey Pro** (ex-HomeyBar, Tim Broddin) | macOS 14+, aussi Apple TV | 5 actions/jour gratuites, puis 12,99 $ une fois | Clé API locale + websocket, Homey Pro / Pro mini seulement | Très complet : appareils par étage/pièce, flows, moods, variables, énergie, caméras, enceintes, Quick Find (⌃⌥L), helper « This Mac » côté Homey, plusieurs Homey | Interface chargée (ce que tu as ressenti), bugs d'icône absente ou d'erreurs opaques remontés en 2026, une charge CPU sur la Homey signalée au début (polling), pas de Homey Cloud, code fermé |
| **HomeWindow** (communauté) | Windows (barre des tâches) | n.c. | Homey Pro | Pendant Windows de HomeBar | Hors cible Mac |
| **App Homey officielle** | App iPad sur Mac Apple Silicon | Gratuite | Cloud/local | Dashboards officiels, tout l'écosystème | Ce n'est pas une app Mac : fenêtre iPad, rien dans la barre de menus |
| **Web app my.homey.app** (+ wrappers type WebCatalog) | Navigateur | Gratuite | Cloud | Complète | Un onglet de plus, pas un accès en un coup d'œil |

À ne pas confondre :
- **Homey Self-Hosted Server pour macOS** (Athom) : il met bien une icône Homey dans la barre de menus, mais c'est le *serveur* Homey qui tourne sur le Mac, pas une télécommande.
- **Desktop Device** / **Mac Monitor** (apps Homey communautaires) : sens inverse, c'est la Homey qui pilote ou surveille le Mac.

### 2.2 Dashboards Homey hors Mac (inspiration UI)

- **Homey Dashboards** (officiel, depuis décembre 2024) : grille de widgets sur mobile et tablette, mode kiosque, plus de 25 widgets natifs, et des widgets apportés par des apps tierces. **C'est le modèle mental que tes utilisateurs ont déjà.**
- **homeydash.com** (fork open source de Homey.ink), **TileDash**, **Homey Dasher** (Docker, glisser-déposer) et **HDashboards** (iOS natif) : des dashboards pour tablette ou navigateur, pas pour la barre de menus.

### 2.3 Références hors Homey (la barre à atteindre)

| App | Écosystème | Pourquoi la regarder |
|---|---|---|
| **Itsyhome** | HomeKit + Home Assistant | Swift natif, **open source MIT**, très bien reçue (9to5Mac, Product Hunt, février 2026). Liens profonds, extension Raycast, plugin Stream Deck. **C'est la meilleure référence technique et UX.** |
| **Homie** | HomeKit | Scènes favorites et capteurs épinglés directement dans la barre de menus |
| **HA Menu** | Home Assistant | Minimaliste, menu natif NSMenu, open source |
| **HomeGlance** | Home Assistant | « Favoris HA dans la barre de menus » : exactement l'angle « dashboard » |

### 2.4 Ce qu'on en retient

1. **Le « tout-en-un » existe déjà** (HomeBar). S'aligner fonction par fonction est une course perdue d'avance.
2. **Les apps les mieux reçues sont des sélections** : des favoris, une poignée de capteurs épinglés. Pas un miroir de toute la maison.
3. **Personne ne réutilise les Dashboards Homey** que l'utilisateur a déjà configurés. C'est le trou du marché.
4. **Homey Cloud n'est couvert par personne** sur Mac. C'est une niche dans la niche, et l'API est plus contraignante (voir §5).
5. **Le pas de côté stratégique** : Itsyhome est open source et déjà multi-backend (HomeKit + HA). Y contribuer un backend Homey est une option à peser sérieusement face à une app partie de zéro.

## 3. Proposition de valeur et périmètre

### Cible
Toi d'abord, puis les possesseurs d'une Homey Pro (2023) ou d'une Pro mini qui passent leur journée sur un Mac et veulent voir et agir en moins de 2 secondes.

### Principes produit
- **Un coup d'œil, un clic.** Toute action courante tient en au plus 2 clics depuis l'icône.
- **Ne rien configurer deux fois.** On réutilise les Dashboards et les favoris Homey quand c'est possible.
- **Natif et silencieux.** SwiftUI, look macOS, pas de compte, pas de cloud tiers, aucune télémétrie.
- **Léger pour la Homey.** Une seule connexion websocket, pas de polling.

### MVP (v0.1) : consulter et agir simplement
| Fonction | Détail |
|---|---|
| Connexion | Homey Pro locale par clé API ; découverte de l'IP ou saisie manuelle ; clé stockée dans le Trousseau |
| Vue « Dashboard » | Grille compacte de tuiles inspirée des widgets Homey : interrupteur, variateur, capteur (température, humidité, conso), flow à lancer |
| Source des tuiles | (a) un Dashboard Homey existant (**vérifié : l'API l'expose**) ; sinon (b) les favoris Homey (appareils, moods, flows) ; sinon (c) une sélection faite dans l'app |
| Temps réel | Abonnement websocket aux changements de capabilities |
| Icône de barre de menus | Icône simple, avec une valeur épinglée en option (ex. « 21,4° » ou « 2,3 kW ») |
| Raccourci global | Ouvrir le panneau au clavier |

### Hors MVP (v0.2 et suivantes, par priorité)
1. Plusieurs dashboards (onglets ou sélecteur)
2. Moods et scènes, alarmes, présence
3. Graphique sparkline sur une tuile capteur (Insights)
4. Intents App Intents / Raccourcis, liens profonds (`app://toggle/<id>`)
5. Notifications Homey en notifications macOS
6. Homey Cloud (OAuth)
7. Widgets du Centre de notifications (WidgetKit)

### Explicitement exclu
Édition de flows, gestion des apps Homey, administration du système, pairing d'appareils. L'app officielle fait ça très bien.

## 4. Esquisse d'interface

```
 ┌─────────────────────────────────────────┐
 │  Maison ▾                      ⚙︎  ●     │  ← sélecteur de dashboard, réglages, état de connexion
 ├─────────────────────────────────────────┤
 │ ┌─────────┐ ┌─────────┐ ┌─────────┐     │
 │ │ 💡 Salon │ │ 💡 Cuis. │ │ 🌡 21,4° │     │  ← tuiles : un clic pour basculer,
 │ │   ON    │ │  60 %   │ │  Salon  │     │    un clic long ou un clic droit pour le détail
 │ └─────────┘ └─────────┘ └─────────┘     │
 │ ┌─────────┐ ┌─────────┐ ┌─────────┐     │
 │ │ ⚡ 2,3kW │ │ ▶ Départ │ │ 🪟 Volet │     │
 │ │  Maison │ │  (flow) │ │  ▲ ■ ▼  │     │
 │ └─────────┘ └─────────┘ └─────────┘     │
 └─────────────────────────────────────────┘
```

- `MenuBarExtra` en style `.window` (popover), d'environ 320 à 360 pt de large, avec une grille de 3 colonnes.
- Le détail d'un appareil s'ouvre en place, pas dans une nouvelle fenêtre.
- Les réglages sont dans une fenêtre séparée et standard.

## 5. Cadrage technique

| Sujet | Choix proposé | Justification |
|---|---|---|
| Langage / UI | Swift 6 + SwiftUI, `MenuBarExtra` | Natif, léger ; même pile que Itsyhome et HomeBar |
| Cible | macOS 14 Sonoma minimum | Comme la concurrence ; donne accès à `@Observable` et `SettingsLink` |
| API | **Homey Web API** en local : HTTP REST + Socket.IO | Documentée sur api.developer.homey.app |
| Auth | **Clé API locale** (Réglages → API Keys dans la web app Homey), envoyée en `Authorization: Bearer` | Simple, locale, sans serveur ; la clé n'est affichée qu'une fois |
| HTTPS local | Hôte `*.homeylocal.com` | Évite les exceptions ATS sur du HTTP en clair |
| Temps réel | Socket.IO, transport websocket uniquement, `subscribe` sur les devices | Évite le polling (le problème de CPU signalé au début de HomeBar) |
| Secret | Trousseau macOS | Évident |
| Distribution | Hors App Store au début (notarisation + Sparkle), App Store ensuite si l'envie vient | Itérations rapides, pas de revue Apple |
| Compatibilité | Homey Pro (2023), Pro mini et **Homey Self-Hosted Server** (vérifié) ; **pas** les Pro 2016-2019 (pas de clé API locale) ; Homey Cloud plus tard | Les clés API locales n'existent que sur Pro 2023 et plus récent ; HomeBar ne mentionne pas le self-hosted |

### Vérifié dans la documentation (16 décembre 2026)

**Dashboards : oui, l'API les expose.** Le gestionnaire s'appelle `ManagerDashboards` (`homeyApi.dashboards`) :
- `GET /api/manager/dashboards/dashboard` liste les dashboards, `GET …/dashboard/:id` en renvoie un. Scope : `homey.dashboard.readonly`.
- Création, modification et suppression existent aussi (scope `homey.dashboard`), mais on n'en a pas besoin.
- Événements temps réel : `dashboard.create`, `dashboard.update`, `dashboard.delete`. L'app peut donc suivre en direct les modifications faites sur le téléphone.
- `appwidget` et `widgetstore` couvrent les widgets fournis par des apps tierces.
- **Limite** : l'objet `Dashboard` n'est documenté que par `id`, `name` et `columns`. Le contenu de `columns` (widgets, appareils référencés, réglages) **n'est pas documenté**.

**Favoris : oui, mais sans documentation officielle.** `GET /api/manager/users/user/me` (scope `homey.user.self`) renvoie `properties.favoriteDevices` et `properties.favoriteFlows` (des tableaux d'identifiants). Le champ n'est pas documenté. On sait qu'il existe parce qu'Athom l'utilise dans son propre dashboard open source homey.ink, repris par homeydash.com. Côté flows, le déclenchement passe par `triggerFlow` ou par `triggerAdvancedFlow` pour un flow avancé.

**Conséquence pour le produit :**
- Les widgets **natifs** de Homey (appareil, flow, capteur…) peuvent être retranscrits en tuiles SwiftUI.
- Les widgets **d'apps tierces** sont des pages HTML/JS. Il faudra soit les ignorer et afficher une tuile « ouvrir dans Homey », soit les afficher dans une WKWebView (v0.2 au plus tôt).
- Plan B, toujours valable : les favoris.

### Vérifié sur une vraie Homey (16 décembre 2026)

Test sur une Homey Self-Hosted Server (Docker sur Unraid) avec une clé API locale : tous les appels répondent 200 (dashboards, appwidget, user/me, devices, flow, advancedflow). **L'API locale de la version self-hosted est la même que celle d'une Homey Pro.**

Structure d'un dashboard :
```
{ id, name, columns: [ { id, widgets: [ { id, type, title, titleHidden, titleModified, data: {…} } ] } ] }
```

| `type` de widget | Champs de `data` | Rendu natif envisagé |
|---|---|---|
| `thermostat` | `deviceId` (+ `settings.comfort/eco/hot`) | Tuile consigne ± et température mesurée |
| `light_zones` | `zoneId`, `subzones` | Tuile « lumières de la pièce » : tout allumer/éteindre + nombre de lampes allumées |
| `energy_usage` | `deviceId` | Puissance instantanée en W/kW (candidate à l'affichage dans la barre de menus) |
| `insights_chart_line` | `logId`, `resolution`, `scale` | Sparkline (v0.2) |
| `batteries_device_low` | aucun | Liste des appareils à pile faible, calculée côté app |
| `app_webview` | `appWidgetId`, `deviceIds`, `settings` | Widget HTML d'une app tierce → tuile « ouvrir dans Homey » (v0.1) |

Autres constats :
- **Favoris** : `user/me.properties` contient `favoriteDevices` et `favoriteMoods`. `favoriteFlows` n'apparaît que si des flows ont été mis en favori. Le plan B est donc confirmé, moods compris.
- **`user/me`** expose aussi `present` et `asleep` : on a la présence de l'utilisateur sans travail supplémentaire.
- **Chaque appareil** a un `ui.quickAction` (`onoff`, `onoff.light`, `quick_open`, `speaker_playing`, `climate_on`…) et un `uiIndicator`. Ce sont exactement l'action en un clic et la valeur à afficher que l'app mobile utilise. Une tuile « appareil » générique se construit directement à partir de ces deux champs.
- **Les capabilities** (`capabilitiesObj`) donnent `value`, `type`, `getable`, `setable`, `title` et `lastUpdated`. C'est suffisant pour un rendu générique.

### Points restant à vérifier (spikes d'une demi-journée)
1. ~~La structure réelle de `columns`~~ : fait, voir ci-dessus. Reste à lister les autres `type` de widgets natifs (seulement 6 ont été observés sur un seul dashboard) en créant un dashboard de test qui les contient tous.
2. **Client Socket.IO en Swift** : `socket.io-client-swift` est-il compatible avec la version de Homey ? Sinon, implémenter un client minimal sur `URLSessionWebSocketTask`.
3. **Scopes minimaux** d'une clé API pour lire les devices et flows, écrire des capabilities et déclencher des flows. Le principe du moindre privilège est à documenter pour l'utilisateur.
4. **Homey Cloud** : le flux OAuth2 passe par le cloud Athom, et des développeurs signalent des scopes manquants (`resource.homey`). C'est à repousser après le MVP.

### Architecture (proposition)
```
HomeyKit (package Swift)      ← client REST + Socket.IO, modèles Device/Capability/Flow/Zone
  └─ HomeyStore (@Observable) ← état temps réel, cache, reconnexion
App
  ├─ MenuBarPanel             ← grille de tuiles
  ├─ TileViews                ← une vue par type de capability
  ├─ Onboarding               ← IP + clé API + test
  └─ Settings
```
Isoler `HomeyKit` dans un package laisse plusieurs portes ouvertes : le réutiliser plus tard (widget, Apple TV, CLI) ou le proposer comme backend à Itsyhome.

## 6. Nom

Contrainte : **éviter « Homey » dans le nom**. C'est une marque d'Athom, et l'App Store refuse souvent un nom qui commence par la marque d'un tiers. HomeyBar a d'ailleurs été publié sous le nom « HomeBar for Homey Pro ». La bonne pratique : un nom propre, puis « for Homey » en sous-titre.

| Nom | Idée | Collision repérée (recherche rapide) |
|---|---|---|
| **Lucarne** ⭐ | La petite fenêtre en haut de la maison = la barre de menus en haut de l'écran. Français, court, imagé | Aucune app trouvée sur l'App Store |
| **Vigie** | Le poste de guet : consulter et surveiller | Aucune app domotique trouvée |
| **Mantel** | La cheminée sur laquelle on pose ce qu'on regarde d'un coup d'œil (en anglais) | Aucune app trouvée |
| **Lintel** | Linteau, le haut de la porte (en anglais) | Aucune app trouvée |
| ~~Perch~~ | « Perché » en haut de l'écran | ✗ Au moins 4 apps de barre de menus portent déjà ce nom |
| ~~Hearth~~ | Le foyer | ✗ Déjà une app de barre de menus pour Home Assistant |
| ~~Hublot~~ | La petite fenêtre | ✗ Marque horlogère, risque juridique |
| ~~Homey Dash~~ | Le nom du dossier actuel | ✗ « Homey » est une marque ; homeydash.com existe déjà |

**Recommandation : « Lucarne — dashboard for Homey ».** Avant de trancher, vérifie la disponibilité du domaine, du nom sur l'App Store Connect et de l'INPI/EUIPO.

## 7. Risques

| Risque | Impact | Parade |
|---|---|---|
| Le contenu des Dashboards (`columns`) n'est pas documenté et peut changer sans préavis | Moyen : l'API existe, mais son format interne n'est pas garanti | Parser tolérant (widget inconnu = tuile « ouvrir dans Homey ») ; plan B : favoris, puis sélection locale |
| Marché très petit, HomeBar déjà installé | Moyen pour un projet perso | Viser d'abord ton propre usage, puis open source ou gratuit pour gagner en visibilité |
| Évolutions de l'API Homey (v12, v13…) | Moyen | Couche `HomeyKit` isolée, tests sur des réponses JSON enregistrées |
| Homey Cloud demandé par les utilisateurs | Faible au début | Annoncé hors périmètre v0.x |

## 8. Prochaines étapes proposées

1. Spikes techniques (§5) : lister les dashboards et favoris, tenir un websocket, basculer une lampe.
2. Maquette cliquable du panneau (SwiftUI Preview) avec 6 tuiles.
3. Décider : **app autonome** ou **backend Homey pour Itsyhome**.
4. Choisir le nom et réserver le domaine et le bundle ID.
5. MVP v0.1 pour ton propre usage pendant 2 semaines.

## Sources

- Fil HomeyBar / HomeBar, forum Homey : https://community.homey.app/t/pc-app-macos-homeybar-control-my-homey-devices-from-my-macos-menu-bar/150303
- HomeBar sur Product Hunt : https://www.producthunt.com/p/homebar-for-homey-pro
- HomeWindow (Windows) : https://community.homey.app/t/pc-app-windows-homewindow-control-your-homey-pro-from-the-windows-taskbar/160334
- App Homey sur l'App Store : https://apps.apple.com/us/app/homey/id1435800024
- Homey Self-Hosted Server pour macOS : https://homey.app/en-ca/news/introducing-the-macos-app-for-homey-self-hosted-server/
- Homey Dashboards : https://homey.app/features/dashboards/ et https://9to5mac.com/2024/12/04/homey-unveils-dashboards-making-smart-home-control-easier-than-ever
- homeydash.com : https://community.homey.app/t/homeydash-com-a-homey-dashboard/13509
- HDashboards (iOS) : https://apps.apple.com/gb/app/hdashboards/id6468835812
- Clés API Homey : https://support.homey.app/hc/en-us/articles/8178797067292
- ManagerDashboards (référence homey-api) : https://athombv.github.io/node-homey-api/HomeyAPIV3Local.ManagerDashboards.html
- ManagerUsers (référence homey-api) : https://athombv.github.io/node-homey-api/HomeyAPIV3Local.ManagerUsers.html
- Lecture des favoris dans homey.ink : https://github.com/athombv/homey.ink/blob/master/app/js/homey.ink.app.js
- Widgets d'apps (SDK) : https://apps.developer.homey.app/the-basics/widgets
- Spécification Socket.IO de la Web API : https://api.developer.homey.app/http-and-socket.io/socket.io-specification
- OAuth2 / Homey Cloud : https://apps.developer.homey.app/cloud/oauth2 et https://community.homey.app/t/missing-scope-resource-homey-after-successful-oauth-flow-scope-not-selectable/153817
- Itsyhome : https://github.com/nickustinov/itsyhome-macos et https://9to5mac.com/2026/02/28/indie-app-spotlight-itsyhome-menu-bar-smart-home-control/
- HA Menu : https://github.com/andrew-codechimp/ha-menu
- Homie (HomeKit) : https://apps.apple.com/us/app/id1533590432
