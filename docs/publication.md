# Aller plus loin : accès hors de chez soi et App Store

Relevé du 17 décembre 2026, à partir de la documentation d'Athom et d'Apple et du paquet `homey-api` 3.21.3. Les points marqués *non vérifié* restent à confirmer en pratique.

## 1. Utiliser Lucarne hors de chez soi

Deux chemins possibles.

### a) Sans rien changer à Lucarne : un VPN vers la maison

La clé API locale marche partout où l'adresse de la Homey est joignable. Un VPN comme Tailscale ou ZeroTier (recommandé par le support Homey), une redirection de port ou un reverse proxy suffit : Lucarne garde la même adresse et la même clé. C'est le plus simple, et il n'y a rien à déclarer chez Athom.

### b) Par le cloud Athom : déclarer une app

Lucarne se connecterait alors avec ton compte Homey (OAuth), puis passerait par le relais d'Athom.

**Ce que tu fais (5 minutes) :**

1. Ouvre https://tools.developer.homey.app et connecte-toi avec ton compte Homey.
2. Va dans *Web API* › *API Clients* et crée un nouveau client.
3. Nom : `Lucarne`. Adresse de retour (*Redirect URL*) : `lucarne://oauth`. Si le portail refuse ce format, essaie `http://127.0.0.1:8765/oauth`.
4. Coche les autorisations (*scopes*) : appareils (lecture et contrôle), dashboards (lecture), flows (démarrage), ambiances, Logique, zones, apps (lecture), utilisateurs (lecture), énergie (lecture), météo.
5. Enregistre. Envoie-moi le **Client ID**. Garde le **Client Secret** pour toi : ne le colle pas dans la conversation, on le rangera dans un fichier local hors de l'historique git.
6. Si l'autorisation « dashboards » n'apparaît pas dans la liste, dis-le moi : c'est le point bloquant.

**Ce qu'on sait :**
- Gratuit et sans validation par Athom jusqu'à 100 utilisateurs. Au-delà, demande d'augmentation (« Request Limit Increase »).
- Risque : un développeur a signalé fin 2025 que les autorisations « dashboards » n'apparaissaient pas pour les clients OAuth, et Athom réserve certaines autorisations élevées (flows, zones, réglages des appareils). Sans lecture des dashboards, ce chemin ne sert à rien pour Lucarne. *Non vérifié.*
- Fonctionnement : connexion Athom (jeton valable 1 h, renouvelable), puis jeton de délégation pour ta Homey, puis session sur sa page distante (`remoteUrl`, indiquée par Athom). Le temps réel passe aussi par ce relais. Les pages des widgets d'apps par le relais : *non vérifié*.
- Pour une app publiée, le secret ne doit pas être livré dans l'app : il faudrait un petit serveur qui fait l'échange de jetons.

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
