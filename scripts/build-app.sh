#!/usr/bin/env bash
# Compile Lucarne en release et l'emballe dans build/Lucarne.app (signature ad hoc, usage local).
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
    <key>CFBundleShortVersionString</key>  <string>0.1.0</string>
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

codesign --force --sign - "$APP"
echo "App : $APP"

if [[ "${1:-}" == "--open" ]]; then
  open "$APP"
fi
