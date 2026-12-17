"""Faux serveur Homey pour le développement : rejoue les réponses de probe-output/.

Usage : python3 scripts/mock-homey.py [port]   (8765 par défaut)
Puis :  HOMEY=http://127.0.0.1:8765 HOMEY_API_KEY=dev swift run Lucarne

Les PUT sur une capability modifient l'état en mémoire, pour tester les actions.
Avec MOCK_UPSTREAM=http://<ip-homey>:<port>, les pages publiques des widgets d'apps (/app/, /js/, /widgets/)
sont relayées depuis la vraie Homey (sans clé). Les courbes Insights sont synthétiques.
Avec MOCK_DEMO_DASHBOARDS=1, deux dashboards fictifs s'ajoutent au vrai, pour tester la navigation.
"""

import json
import math
import os
import time
import urllib.request
from datetime import datetime, timedelta, timezone
import pathlib
import re
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ROOT = pathlib.Path(__file__).resolve().parent.parent / "probe-output"
ROUTES = {
    "/api/manager/dashboards/dashboard": "dashboards",
    "/api/manager/dashboards/appwidget": "appwidgets",
    "/api/manager/users/user/me": "me",
    "/api/manager/devices/device": "devices",
    "/api/manager/flow/flow": "flows",
    "/api/manager/flow/advancedflow": "advflows",
    "/api/manager/zones/zone": "zones",
}
STATE = {}
for path, name in ROUTES.items():
    file = ROOT / f"{name}.json"
    if file.exists():
        STATE[path] = json.loads(file.read_text())

# MOCK_DEMO_DASHBOARDS=1 : ajoute deux dashboards fictifs, faits de widgets du premier, pour tester la navigation.
if os.environ.get("MOCK_DEMO_DASHBOARDS") == "1" and "/api/manager/dashboards/dashboard" in STATE:
    boards = STATE["/api/manager/dashboards/dashboard"]
    first = next(iter(boards.values()))
    widgets = [w for c in first["columns"] for w in c["widgets"]]
    def pick(*types):
        return [w for w in widgets if w["type"] in types]
    for i, (name, kinds) in enumerate([("Énergie", ("energy_usage", "insights_chart_line", "batteries_device_low")),
                                        ("Chauffage", ("thermostat", "app_webview"))]):
        boards[f"demo-{i}"] = {"id": f"demo-{i}", "name": name, "columns": [{"id": f"demo-col-{i}", "widgets": pick(*kinds)}]}

UPSTREAM = os.environ.get("MOCK_UPSTREAM", "").rstrip("/")
PUBLIC_PREFIXES = ("/app/", "/js/", "/widgets/")
INSIGHTS = re.compile(r"^/api/manager/insights/log/[^/]+/[^/]+/entry")


def synthetic_insights():
    now = datetime.now(timezone.utc).replace(minute=0, second=0, microsecond=0)
    values = []
    for i in range(48):
        t = now - timedelta(minutes=30 * (47 - i))
        v = 600 + 220 * math.sin(i / 7.0) + 40 * math.sin(i / 2.3)
        values.append({"t": t.isoformat().replace("+00:00", ".000Z"), "v": round(v, 1)})
    return {"values": values}


CAPABILITY = re.compile(r"^/api/manager/devices/device/([^/]+)/capability/([^/]+)$")


class Handler(BaseHTTPRequestHandler):
    def _reply(self, status, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _authorized(self):
        if not self.headers.get("Authorization", "").startswith("Bearer "):
            self._reply(401, {"error": "Missing token"})
            return False
        return True

    def _proxy(self):
        try:
            with urllib.request.urlopen(UPSTREAM + self.path, timeout=5) as r:
                data = r.read()
                self.send_response(r.status)
                self.send_header("Content-Type", r.headers.get("Content-Type", "application/octet-stream"))
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
        except Exception as e:
            self._reply(502, {"error": str(e)})

    def do_GET(self):
        if UPSTREAM and self.path.startswith(PUBLIC_PREFIXES):
            return self._proxy()
        if not self._authorized():
            return
        if INSIGHTS.match(self.path):
            return self._reply(200, synthetic_insights())
        if self.path.startswith("/api/manager/apps/app/") and self.path.endswith("/locale"):
            return self._reply(200, {})
        if self.path in STATE:
            self._reply(200, STATE[self.path])
        else:
            self._reply(404, {"error": "Not found"})

    def do_PUT(self):
        if not self._authorized():
            return
        match = CAPABILITY.match(self.path)
        length = int(self.headers.get("Content-Length", 0))
        body = json.loads(self.rfile.read(length) or b"{}")
        devices = STATE.get("/api/manager/devices/device", {})
        if match and match[1] in devices:
            cap = (devices[match[1]].get("capabilitiesObj") or {}).get(match[2])
            if cap is not None:
                cap["value"] = body.get("value")
                self._reply(200, {})
                return
        self._reply(404, {"error": "Not found"})

    def do_POST(self):
        if self._authorized():
            self._reply(200, {})

    def log_message(self, fmt, *args):
        # Journal sans identifiants : méthode, chemin générique, statut.
        path = re.sub(r"[0-9a-f-]{20,}", "<id>", self.path)
        sys.stderr.write(f"{self.command} {path} -> {args[1] if len(args) > 1 else ''}\n")


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8765
    print(f"Mock Homey sur http://127.0.0.1:{port} ({len(STATE)} routes chargées)", flush=True)
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
