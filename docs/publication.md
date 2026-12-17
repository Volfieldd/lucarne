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

### Déjà en place (17 décembre 2026)

- **Projet Xcode** `Lucarne.xcodeproj`, schéma « Lucarne App Store ». La cible app compile `Sources/Lucarne` et utilise HomeyKit par le paquet Swift local. Le paquet et `scripts/build-app.sh` restent le chemin de développement.
- **Sandbox** (`App/Lucarne.entitlements`) : `app-sandbox` et `network.client`, rien d'autre. Vérifié : l'app tourne sandboxée, se connecte en HTTP à une adresse IP et charge les dashboards, sans refus du système.
- **Info.plist** (`App/Info.plist`) : catégorie Utilitaires, pas d'icône dans le Dock, chiffrement standard seulement (`ITSAppUsesNonExemptEncryption` à NO), textes réseau local et Bonjour.
- **Fichier de confidentialité** (`App/PrivacyInfo.xcprivacy`) : aucun pistage, aucune donnée collectée ; UserDefaults pour les réglages de l'app (raison CA92.1).
- **Icône** : une lucarne éclairée sur un toit, la nuit (`scripts/make-icon.swift` la redessine).
- **Mode démo** : « Essayer sans Homey » sur l'écran de connexion. Une maison fictive avec deux dashboards et presque tous les types de widgets ; les boutons marchent, rien n'est piloté. C'est ce que le testeur d'Apple utilisera.
- Signature : équipe KJ6YPU7455, signature automatique, identifiant `app.lucarne.mac`.

### Encore à vérifier sur ton Mac

L'app sandboxée a ses propres réglages : il faut se reconnecter une fois. macOS peut demander l'accès au réseau local (accepter) et l'accès à la clé déjà rangée dans le Trousseau.
- connexion à ta vraie Homey et enregistrement de la clé ;
- découverte automatique de la Homey (Bonjour) ;
- ouverture à l'ouverture de session et raccourci Contrôle + Option + H.

### Ce que tu fais pour publier

1. Dans Xcode : *Settings › Accounts*, vérifier que ton compte développeur est connecté.
2. Dans App Store Connect : *Apps › +* ; plateforme macOS, nom « Lucarne », identifiant `app.lucarne.mac` (à enregistrer d'abord dans *Certificates, Identifiers & Profiles* si on te le demande), langue principale français.
3. Ouvrir `Lucarne.xcodeproj`, choisir le schéma « Lucarne App Store », puis *Product › Archive*. Dans l'Organizer : *Distribute App › App Store Connect*. Xcode crée lui-même le certificat de distribution.
4. Remplir la fiche : description (« pour Homey » seulement dans le texte, pas dans le nom), captures (le mode démo convient), adresse de la politique de confidentialité, prix.
5. Notes pour la revue : « Lucarne a besoin d'une Homey (box domotique d'Athom). Pour tester sans Homey : écran de connexion › Essayer sans Homey. Les widgets d'apps tierces sont des pages servies par la Homey de l'utilisateur, affichées telles quelles. »
6. Accepter les contrats du programme développeur dans App Store Connect si ce n'est pas déjà fait.

**Page de support et politique de confidentialité :** `docs/support.html` et `docs/confidentialite.html` (français et anglais), servies par GitHub Pages depuis le dossier `docs/` du dépôt `Volfieldd/lucarne` :

- URL d'assistance : https://volfieldd.github.io/lucarne/support.html
- Politique de confidentialité : https://volfieldd.github.io/lucarne/confidentialite.html

GitHub Pages ne marche gratuitement que sur un dépôt public. Le contact passe par les tickets GitHub du même dépôt (modèles dans `.github/ISSUE_TEMPLATE`).

## Sources

- Athom : https://api.developer.homey.app/ (spécifications HTTP et Socket.IO), https://tools.developer.homey.app/api/clients, https://community.homey.app/t/web-api-client-scopes/146746
- Apple : https://developer.apple.com/app-store/review/guidelines/, https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy, https://developer.apple.com/documentation/security/customizing-the-notarization-workflow
