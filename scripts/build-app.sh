#!/usr/bin/env bash
# Compile Lucarne en release et l'emballe dans build/Lucarne.app.
# Signature : LUCARNE_SIGN_IDENTITY si défini, sinon le premier certificat « Developer ID Application » ou
# « Apple Development » du trousseau, sinon ad hoc. Avec un vrai certificat, la signature reste la même d'une
# compilation à l'autre : macOS ne redemande plus l'accès à la clé API rangée dans le Trousseau.
# Usage : ./scripts/build-app.sh [--open]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/Lucarne.app"
cd "$ROOT"

swift build -c release --product Lucarne
BIN="$(swift build -c release --product Lucarne --show-bin-path)/Lucarne"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Lucarne"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>          <string>app.lucarne.mac</string>
    <key>CFBundleName</key>                <string>Lucarne</string>
    <key>CFBundleDisplayName</key>         <string>Lucarne</string>
    <key>CFBundleExecutable</key>          <string>Lucarne</string>
    <key>CFBundlePackageType</key>         <string>APPL</string>
    <key>CFBundleShortVersionString</key>  <string>1.0.0</string>
    <key>CFBundleVersion</key>             <string>1</string>
    <key>CFBundleDevelopmentRegion</key>   <string>fr</string>
    <key>LSMinimumSystemVersion</key>      <string>14.0</string>
    <!-- App de barre de menus : pas d'icône dans le Dock. -->
    <key>LSUIElement</key>                 <true/>
    <!-- Accès à la Homey sur le réseau local (invite système sur macOS 15+). -->
    <key>NSLocalNetworkUsageDescription</key>
    <string>Lucarne se connecte à ta Homey sur le réseau local pour afficher et piloter ton dashboard.</string>
    <!-- Découverte des Homey par mDNS / Bonjour. -->
    <key>NSBonjourServices</key>
    <array>
        <string>_homey._tcp</string>
    </array>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key> <true/>
    </dict>
</dict>
</plist>
PLIST

IDENTITY="${LUCARNE_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
  IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
  IDENTITY="$(grep -o '"Developer ID Application: [^"]*"' <<<"$IDENTITIES" | head -1 | tr -d '"' || true)"
  [[ -z "$IDENTITY" ]] && IDENTITY="$(grep -o '"Apple Development: [^"]*"' <<<"$IDENTITIES" | head -1 | tr -d '"' || true)"
fi
if [[ -n "$IDENTITY" ]]; then
  codesign --force --options runtime --sign "$IDENTITY" "$APP"
  echo "Signée : $IDENTITY"
else
  codesign --force --sign - "$APP"
  echo "Signée ad hoc (aucun certificat trouvé) : le Trousseau redemandera l'accès après chaque compilation."
fi
echo "App : $APP"

if [[ "${1:-}" == "--open" ]]; then
  open "$APP"
fi
