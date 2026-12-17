#!/usr/bin/env bash
# Sonde l'API locale d'une Homey Pro pour vérifier ce qu'elle expose :
# Dashboards (structure des colonnes et widgets) et favoris de l'utilisateur.
#
# Usage :
#   HOMEY_URL=http://192.168.1.42 ./scripts/probe-homey.sh
# La clé API est demandée de façon masquée (ou lue dans HOMEY_TOKEN).
# Clé à créer dans la web app Homey : Réglages → API Keys, en lecture seule :
#   homey.dashboard.readonly, homey.user.self, homey.device.readonly, homey.flow.readonly, homey.zone.readonly
#
# Les réponses brutes sont écrites dans probe-output/ (à ne pas committer).
# Le résumé affiché à la fin ne contient que la STRUCTURE (noms de champs, compteurs),
# pas tes valeurs : tu peux le copier-coller sans exposer ta maison.

set -euo pipefail

# Accepte aussi HOMEY (IP, hôte ou URL) et HOMEY_API_KEY.
HOMEY_URL="${HOMEY_URL:-${HOMEY:-}}"
HOMEY_TOKEN="${HOMEY_TOKEN:-${HOMEY_API_KEY:-}}"
: "${HOMEY_URL:?Définis HOMEY_URL (ou HOMEY), ex. HOMEY_URL=http://192.168.1.42}"
[[ "$HOMEY_URL" =~ ^https?:// ]] || HOMEY_URL="http://$HOMEY_URL"
HOMEY_URL="${HOMEY_URL%/}"

if [[ -z "${HOMEY_TOKEN:-}" ]]; then
  read -r -s -p "Clé API Homey : " HOMEY_TOKEN
  echo
fi

command -v jq >/dev/null || { echo "jq est requis (brew install jq)"; exit 1; }

OUT="$(cd "$(dirname "$0")/.." && pwd)/probe-output"
mkdir -p "$OUT"

fetch() { # $1 = nom du fichier, $2 = chemin API
  local code
  code=$(curl -sS -o "$OUT/$1.json" -w '%{http_code}' \
    -H "Authorization: Bearer $HOMEY_TOKEN" "$HOMEY_URL$2") || code="ERR"
  printf '%-12s %s  %s\n' "$1" "$code" "$2"
}

echo "== Appels"
fetch dashboards /api/manager/dashboards/dashboard
fetch appwidgets /api/manager/dashboards/appwidget
fetch me         /api/manager/users/user/me
fetch devices    /api/manager/devices/device
fetch flows      /api/manager/flow/flow
fetch advflows   /api/manager/flow/advancedflow
fetch zones      /api/manager/zones/zone

# Structure d'un JSON : chemins de clés uniques, indices de tableau remplacés par [].
# Les clés-identifiants (UUID) sont normalisées en <id>.
schema() {
  jq -r '[paths | map(
            if type == "number" then "[]"
            elif test("^[0-9a-f-]{20,}$") then "<id>"
            else . end) | join(".")] | unique | .[]' "$OUT/$1.json" 2>/dev/null \
    || echo "  (réponse non JSON : $(head -c 200 "$OUT/$1.json"))"
}

echo
echo "== Dashboards"
jq -r 'if type == "object" then
         "nombre : \(length)",
         (.[] | "  - colonnes : \(.columns | length)")
       else "réponse inattendue" end' "$OUT/dashboards.json" 2>/dev/null || true
echo "-- structure :"
schema dashboards

echo
echo "== Types de widgets utilisés (champ \"type\" ou \"id\" de widget s'il existe)"
jq -r '[.. | objects | select(has("type")) | .type | strings] | group_by(.) | map("\(.[0]) ×\(length)") | .[]' \
  "$OUT/dashboards.json" 2>/dev/null || true

echo
echo "== Favoris utilisateur (user/me .properties)"
jq -r '.properties // {} | to_entries[] | "  \(.key) : \(if (.value|type)=="array" then "tableau de \(.value|length)" else (.value|type) end)"' \
  "$OUT/me.json" 2>/dev/null || echo "  (pas de .properties)"

echo
echo "== Compteurs"
for f in devices flows advflows appwidgets zones; do
  printf '  %-10s %s\n' "$f" "$(jq -r 'if type=="object" then length else "?" end' "$OUT/$f.json" 2>/dev/null || echo '?')"
done

echo
echo "Réponses brutes : $OUT"
