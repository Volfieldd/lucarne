# Aller plus loin : accès hors de chez soi et App Store

Relevé du 17 décembre 2026, à partir de la documentation d'Athom et d'Apple et du paquet `homey-api` 3.21.3. Les points marqués *non vérifié* restent à confirmer en pratique.

## 1. Utiliser Lucarne hors de chez soi

Deux chemins possibles.

### a) Sans rien changer à Lucarne : un VPN vers la maison

La clé API locale marche partout où l'adresse de la Homey est joignable. Un VPN comme Tailscale ou ZeroTier (recommandé par le support Homey), une redirection de port ou un reverse proxy suffit : Lucarne garde la même adresse et la même clé. C'est le plus simple, et il n'y a rien à déclarer chez Athom.

### b) Par le cloud Athom : impossible pour Lucarne

Vérifié le 17 décembre 2026 dans le code du portail https://tools.developer.homey.app : le formulaire de création d'un client OAuth propose exactement 17 autorisations.

| Proposées | Absentes |
|---|---|
| zones (lecture) ; appareils (lecture, contrôle) ; flows (lecture, démarrage) ; ambiances (lecture, activation) ; Logique (lecture, écriture) ; utilisateurs, présence, notifications, Insights, énergie, apps (lecture) | **dashboards** (`homey.dashboard.readonly`) ; météo (`homey.geolocation.readonly`) |

Or le paquet officiel `homey-api` exige `homey.dashboard.readonly` pour lire la liste des dashboards, les widgets d'apps et le contenu des notes. Un administrateur d'Athom a écrit sur le forum le 15 décembre 2025 que les clients OAuth ne peuvent pas avoir certaines autorisations « pour des raisons de sécurité ». Aucune annonce depuis.

Conclusion : un client Athom ne peut pas lire tes dashboards, donc Lucarne ne peut pas fonctionner par le cloud. À revoir seulement si Athom ajoute l'autorisation « dashboards ».

Rappels pour plus tard : gratuit jusqu'à 100 utilisateurs ; jeton d'accès d'une heure ; accès distant par `remoteUrl` (relais Athom) et jeton de délégation ; pour une app publiée, le secret ne doit pas être livré dans l'app.

## 2. Publier sur le Mac App Store

**Ce qu'il faut ajouter à Lucarne :**
- Un projet Xcode avec une cible « App macOS » qui utilise le paquet Swift actuel : un exécutable SwiftPM seul ne peut pas être envoyé à App Store Connect. Ensuite `xcodebuild archive`, puis envoi avec Xcode ou Transporter.
- La sandbox : autorisations `app-sandbox` et `network.client`. Le Trousseau, Bonjour, le réseau local et WKWebView sont couverts. `NSLocalNetworkUsageDescription`, `NSBonjourServices` et `NSAllowsLocalNetworking` sont déjà dans l'app.
- Un fichier de confidentialité (`PrivacyInfo.xcprivacy`) et une page de politique de confidentialité.
- Un mode démo pour la revue d'Apple, qui n'a pas de Homey : par exemple le faux serveur intégré à l'app, plus une vidéo.

**Points de vigilance à la revue :**
- Le nom : « Homey » est une marque d'Athom. Garder « Lucarne », écrire « pour Homey » seulement dans la description, pas de logo Homey.
- Les widgets d'apps affichés en page web viennent de la Homey de l'utilisateur : à expliquer dans les notes à la revue (règle sur le code téléchargé). L'essentiel de l'app est natif, ce qui joue en notre faveur.

**Ce que tu fais :**
- Dans App Store Connect : créer l'app (identifiant `app.lucarne.mac`), la fiche, les captures, le prix.
- Accepter les contrats et les éventuels formulaires fiscaux du programme développeur.
- Me dire si tu veux d'abord une diffusion hors App Store (signature Developer ID et notarisation : plus rapide, sans revue).

## Sources

- Athom : https://api.developer.homey.app/ (spécifications HTTP et Socket.IO), https://tools.developer.homey.app/api/clients, https://community.homey.app/t/web-api-client-scopes/146746
- Apple : https://developer.apple.com/app-store/review/guidelines/, https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy, https://developer.apple.com/documentation/security/customizing-the-notarization-workflow
