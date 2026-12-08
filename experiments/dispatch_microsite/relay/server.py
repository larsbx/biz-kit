"""Stdlib HTTP front: the hub, one microsite per service, and a JSON API.

    GET  /                  hub: free-text intake + directory of every service
    GET  /s/<slug>          that service's microsite (also: Host <slug>.<anything>)
    GET  /ops               ops board
    GET  /static/<asset>    site.css, app.js
    GET  /api/services      the service catalog
    POST /api/requests      {text, zip, service?} → runs the agent pipeline, returns the job view
    GET  /api/jobs/<id>     job view at the current clock
    GET  /api/ops           every job view + counts

The API sends permissive CORS headers so statically exported microsites on
their own domains can call it.
"""
from __future__ import annotations

import argparse
import json
import os
import time
import uuid
from collections import Counter
from dataclasses import asdict
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Callable

from .agents import list_price, plan, triage_rules
from .ledger import Ledger, fold
from .services import SERVICES
from .sites import ASSETS, ROOT, build, catalog_markdown, render_hub, render_ops, render_service

HTML = "text/html; charset=utf-8"
CTYPE = {".css": "text/css; charset=utf-8", ".js": "text/javascript; charset=utf-8"}


def make_app(ledger: Ledger, classify=triage_rules, minute: float = 1.0,
             clock: Callable[[], float] = time.time):
    pages = {"": render_hub().encode(), "ops": render_ops().encode(),
             **{f"s/{s}": render_service(svc).encode() for s, svc in SERVICES.items()}}
    assets = {a: (ROOT / "static" / a).read_bytes() for a in ASSETS}
    catalog = [asdict(s) | {"quote": list_price(s)} for s in SERVICES.values()]

    def submit(body: dict) -> tuple[int, dict]:
        text, zip_code = str(body.get("text", "")).strip(), str(body.get("zip", "")).strip()
        service = body.get("service") or None
        if not 5 <= len(text) <= 1000:
            return 400, {"error": "describe the problem in 5–1000 characters"}
        if not (len(zip_code) == 5 and zip_code.isdigit()):
            return 400, {"error": "zip must be 5 digits"}
        if service is not None and service not in SERVICES:
            return 400, {"error": "unknown service"}
        job, now = uuid.uuid4().hex[:8], clock()
        ledger.append(plan(job, text, zip_code, now, classify=classify, minute=minute, service=service))
        return 201, fold(job, ledger.events, now)

    def ops() -> dict:
        now = clock()
        views = [fold(j, ledger.events, now) for j in reversed(ledger.jobs())]
        return {"jobs": [{k: v for k, v in j.items() if k != "trace"} for j in views],
                "by_status": Counter(j["status"] for j in views),
                "by_service": Counter(j.get("service") for j in views if j.get("service"))}

    class Handler(BaseHTTPRequestHandler):
        server_version = "relay-poc/0.2"

        def _send(self, code: int, payload, ctype="application/json") -> None:
            body = payload if isinstance(payload, bytes) else json.dumps(payload).encode()
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            if ctype == "application/json":
                self.send_header("Access-Control-Allow-Origin", "*")
            self.end_headers()
            self.wfile.write(body)

        def do_OPTIONS(self) -> None:
            self.send_response(204)
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Content-Type")
            self.end_headers()

        def do_GET(self) -> None:
            p = self.path.split("?")[0].strip("/")
            sub = self.headers.get("Host", "").split(":")[0].split(".")[0]
            if p == "" and sub in SERVICES:                     # <slug>.example.com
                return self._send(200, pages[f"s/{sub}"], HTML)
            if p in pages:
                return self._send(200, pages[p], HTML)
            if p.startswith("static/") and p[7:] in assets:
                return self._send(200, assets[p[7:]], CTYPE[Path(p).suffix])
            if p == "api/services":
                return self._send(200, catalog)
            if p == "api/ops":
                return self._send(200, ops())
            if p.startswith("api/jobs/") and p[9:] in ledger.jobs():
                return self._send(200, fold(p[9:], ledger.events, clock()))
            self._send(404, {"error": "not found"})

        def do_POST(self) -> None:
            if self.path.rstrip("/") != "/api/requests":
                return self._send(404, {"error": "not found"})
            try:
                n = min(int(self.headers.get("Content-Length", 0)), 8192)
                body = json.loads(self.rfile.read(n) or b"{}")
            except (ValueError, json.JSONDecodeError):
                return self._send(400, {"error": "invalid JSON"})
            self._send(*submit(body if isinstance(body, dict) else {}))

        def log_message(self, fmt, *args) -> None:
            if os.environ.get("RELAY_QUIET") is None:
                super().log_message(fmt, *args)

    return Handler


def main() -> None:
    ap = argparse.ArgumentParser(description="Relay dispatch POC")
    sub = ap.add_subparsers(dest="cmd")
    b = sub.add_parser("build", help="export the hub and one static site per service")
    b.add_argument("dist", type=Path)
    b.add_argument("--api", required=True, help="origin of the running API, e.g. https://api.example.com")
    b.add_argument("--domain", help="serve each service at https://<slug>.<domain>/ (else sibling dirs)")
    sub.add_parser("catalog", help="regenerate CATALOG.md from the service table")
    ap.add_argument("--port", type=int, default=8080)
    ap.add_argument("--minute", type=float, default=1.0, help="real seconds per simulated minute")
    ap.add_argument("--log", type=Path, help="persist events to this JSONL file")
    ap.add_argument("--claude", action="store_true", help="triage with Claude (needs the anthropic SDK)")
    a = ap.parse_args()

    if a.cmd == "build":
        sites = build(a.dist, a.api.rstrip("/"), a.domain)
        print(f"wrote hub + {len(sites)} service sites to {a.dist}/ (manifest: sites.json)")
        return

    if a.cmd == "catalog":
        (ROOT / "CATALOG.md").write_text(catalog_markdown())
        print(f"wrote {ROOT / 'CATALOG.md'}")
        return

    classify = triage_rules
    if a.claude:
        from .llm import claude_triage
        classify = claude_triage() or triage_rules
        print("triage:", "claude" if classify is not triage_rules else "rules (anthropic SDK not installed)")
    server = ThreadingHTTPServer(("0.0.0.0", a.port), make_app(Ledger(a.log), classify, a.minute))
    print(f"relay POC on http://localhost:{a.port}  ·  {len(SERVICES)} service sites at /s/<slug>  ·  ops: /ops")
    server.serve_forever()


if __name__ == "__main__":
    main()
