#!/usr/bin/env python3
"""CloudLab web app - a tiny web service used to demonstrate the Harbor registry.

It is packaged as a container image, pushed to Harbor, scanned, pulled back
and run. It has no third-party dependencies (Python standard library only),
which keeps the image small and its attack surface low.

Endpoints
    /          - HTML status page
    /api/info  - JSON: version, container hostname, start time
    /health    - JSON health probe used by Docker's HEALTHCHECK
"""
import json
import os
import platform
import signal
import socket
import sys
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

VERSION = os.environ.get("APP_VERSION", "dev")
PORT = int(os.environ.get("PORT", "8000"))
STARTED = datetime.now(timezone.utc).isoformat(timespec="seconds")
HOST = socket.gethostname()

PAGE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>CloudLab Web App v{version}</title>
<style>
  body {{ font-family: Segoe UI, Arial, sans-serif; background:#0f172a; color:#e2e8f0;
         display:flex; min-height:100vh; align-items:center; justify-content:center; margin:0; }}
  .card {{ background:#1e293b; border-radius:14px; padding:36px 44px; max-width:560px;
          box-shadow:0 10px 30px rgba(0,0,0,.35); }}
  h1 {{ margin:0 0 6px; font-size:26px; }}
  .badge {{ display:inline-block; background:#22c55e; color:#052e16; border-radius:999px;
           padding:3px 12px; font-weight:600; font-size:14px; }}
  table {{ margin-top:20px; border-collapse:collapse; width:100%; }}
  td {{ padding:7px 4px; border-bottom:1px solid #334155; }}
  td:first-child {{ color:#94a3b8; width:45%; }}
  p.note {{ color:#94a3b8; font-size:13px; margin-top:22px; }}
</style>
</head>
<body>
<div class="card">
  <h1>CloudLab Web App</h1>
  <span class="badge">version {version}</span>
  <table>
    <tr><td>Container hostname</td><td>{host}</td></tr>
    <tr><td>Started (UTC)</td><td>{started}</td></tr>
    <tr><td>Python</td><td>{python}</td></tr>
    <tr><td>Image delivered by</td><td>Harbor private registry (cloudlab-apps project)</td></tr>
  </table>
  <p class="note">This page is served from a container image that was built, pushed to Harbor,
  scanned for vulnerabilities, and pulled back before running.</p>
</div>
</body>
</html>
"""


def info():
    return {
        "app": "cloudlab-webapp",
        "version": VERSION,
        "hostname": HOST,
        "started_utc": STARTED,
        "python": platform.python_version(),
    }


class Handler(BaseHTTPRequestHandler):
    server_version = "cloudlab-webapp"

    def _send(self, code, body, content_type):
        data = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):  # noqa: N802 (name required by BaseHTTPRequestHandler)
        if self.path == "/health":
            self._send(200, json.dumps({"status": "ok"}), "application/json")
        elif self.path == "/api/info":
            self._send(200, json.dumps(info(), indent=2), "application/json")
        elif self.path == "/":
            i = info()
            self._send(200, PAGE.format(version=i["version"], host=i["hostname"],
                                        started=i["started_utc"], python=i["python"]),
                       "text/html; charset=utf-8")
        else:
            self._send(404, json.dumps({"error": "not found"}), "application/json")

    def log_message(self, fmt, *args):
        print(f"{self.address_string()} - {fmt % args}", flush=True)


def _stop(signum, _frame):
    # Docker and Kubernetes send SIGTERM before stopping a container. As the
    # container's main process (PID 1) the app must handle it itself,
    # otherwise it is killed only after the grace period (30 s by default).
    print(f"received signal {signum} - shutting down", flush=True)
    sys.exit(0)


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, _stop)
    print(f"cloudlab-webapp v{VERSION} listening on port {PORT}", flush=True)
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
