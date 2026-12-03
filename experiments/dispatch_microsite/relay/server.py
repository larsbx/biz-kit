"""Stdlib HTTP front: the microsite plus a small JSON API over the ledger.

    GET  /                  microsite (customer intake + live tracker)
    GET  /ops               same page, ops board view
    GET  /api/catalog       trades, coverage metros, network size
    POST /api/requests      {text, zip} → runs the agent pipeline, returns the job view
    GET  /api/jobs/<id>     job view at the current clock
    GET  /api/ops           every job view + counts
"""
from __future__ import annotations

import argparse
import json
import os
import time
import uuid
from collections import Counter
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Callable

from .agents import plan, triage_rules
from .catalog import METROS, TRADES
from .ledger import Ledger, fold
from .network import NETWORK

PAGE = (Path(__file__).resolve().parent.parent / "static" / "index.html").read_bytes()


def make_app(ledger: Ledger, classify=triage_rules, minute: float = 1.0,
             clock: Callable[[], float] = time.time):
    catalog = {
        "trades": {k: {"label": t.label, "licensed": t.licensed, "callout": t.callout} for k, t in TRADES.items()},
        "metros": [{"name": m.name, "state": m.state, "lat": m.lat, "lon": m.lon} for m in METROS],
        "partners": len(NETWORK),
    }

    def submit(body: dict) -> tuple[int, dict]:
        text, zip_code = str(body.get("text", "")).strip(), str(body.get("zip", "")).strip()
        if not 5 <= len(text) <= 1000:
            return 400, {"error": "describe the problem in 5–1000 characters"}
        if not (len(zip_code) == 5 and zip_code.isdigit()):
            return 400, {"error": "zip must be 5 digits"}
        job = uuid.uuid4().hex[:8]
        now = clock()
        ledger.append(plan(job, text, zip_code, now, classify=classify, minute=minute))
        return 201, fold(job, ledger.events, now)

    def ops() -> dict:
        now = clock()
        views = [fold(j, ledger.events, now) for j in reversed(ledger.jobs())]
        return {"jobs": [{k: v for k, v in j.items() if k != "trace"} for j in views],
                "by_status": Counter(j["status"] for j in views),
                "by_trade": Counter(j.get("trade") for j in views if j.get("trade"))}

    class Handler(BaseHTTPRequestHandler):
        server_version = "relay-poc/0.1"

        def _send(self, code: int, payload, ctype="application/json") -> None:
            body = payload if isinstance(payload, bytes) else json.dumps(payload).encode()
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self) -> None:
            p = self.path.split("?")[0].rstrip("/") or "/"
            if p in ("/", "/ops"):
                return self._send(200, PAGE, "text/html; charset=utf-8")
            if p == "/api/catalog":
                return self._send(200, catalog)
            if p == "/api/ops":
                return self._send(200, ops())
            if p.startswith("/api/jobs/"):
                job = p.rsplit("/", 1)[1]
                if job in ledger.jobs():
                    return self._send(200, fold(job, ledger.events, clock()))
            self._send(404, {"error": "not found"})

        def do_POST(self) -> None:
            if self.path != "/api/requests":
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
    ap.add_argument("--port", type=int, default=8080)
    ap.add_argument("--minute", type=float, default=1.0, help="real seconds per simulated minute")
    ap.add_argument("--log", type=Path, help="persist events to this JSONL file")
    ap.add_argument("--claude", action="store_true", help="triage with Claude (needs the anthropic SDK)")
    a = ap.parse_args()

    classify = triage_rules
    if a.claude:
        from .llm import claude_triage
        classify = claude_triage() or triage_rules
        print("triage:", "claude" if classify is not triage_rules else "rules (anthropic SDK not installed)")
    server = ThreadingHTTPServer(("0.0.0.0", a.port), make_app(Ledger(a.log), classify, a.minute))
    print(f"relay POC on http://localhost:{a.port}  (ops board: /ops)")
    server.serve_forever()


if __name__ == "__main__":
    main()
