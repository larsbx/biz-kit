import json
import threading
import unittest
import urllib.request
from dataclasses import replace
from http.server import ThreadingHTTPServer

import re

from relay.agents import guarded, match, pin, plan, quote, safety_screen, triage_rules
from relay.catalog import TRADES
from relay.services import SERVICES, by_trade
from relay.sites import build, catalog_markdown, render_hub, render_service
from html import escape
from relay.geo import locate, metro_for_zip
from relay.ledger import Ledger, fold
from relay.network import NETWORK
from relay.server import make_app

T0 = 1_800_000_000.0


def types(events):
    return [e.type for e in events]


class Triage(unittest.TestCase):
    CASES = {
        "Flat tire on my car in the Target parking lot": "roadside",
        "Need a tow, car broke down and won't move": "towing",
        "Burst pipe under the kitchen sink, water everywhere": "plumbing",
        "Breaker keeps tripping and an outlet is dead": "electrical",
        "Furnace died, no heat and it's 20 degrees": "hvac",
        "Locked out of my apartment, lost key": "locksmith",
        "Locked my keys in car at the gym": "roadside",
        "Mount a TV and patch some drywall": "handyman",
    }

    def test_trade(self):
        for text, trade in self.CASES.items():
            with self.subTest(text=text):
                self.assertEqual(triage_rules(text).trade, trade)

    def test_urgency(self):
        self.assertEqual(triage_rules("burst pipe").urgency, "emergency")
        self.assertEqual(triage_rules("leaky faucet, can someone come today").urgency, "urgent")
        self.assertEqual(triage_rules("leaky faucet next week").urgency, "scheduled")

    def test_gas_halts(self):
        t = triage_rules("I smell gas near the water heater")
        self.assertEqual((t.hazard, t.urgency), ("halt", "emergency"))

    def test_unknown_is_low_confidence_general_repair(self):
        t = triage_rules("help please")
        self.assertEqual((t.service, t.trade, t.confidence), ("general-repair", "handyman", "low"))

    def test_guard_floor_cannot_be_lowered(self):
        careless = lambda text: replace(triage_rules("faucet drip"), hazard="none")  # noqa: E731
        self.assertEqual(guarded(careless)("there is smoke coming from the panel").hazard, "halt")


class Catalog(unittest.TestCase):
    def test_every_trade_is_broadly_enumerated(self):
        for trade in TRADES:
            with self.subTest(trade=trade):
                self.assertGreaterEqual(len(by_trade(trade)), 15)

    def test_slugs_unique_and_urlsafe(self):
        self.assertEqual(len(SERVICES), sum(len(by_trade(t)) for t in TRADES))
        self.assertTrue(all(re.fullmatch(r"[a-z0-9]+(-[a-z0-9]+)*", s) for s in SERVICES))

    def test_each_service_triages_to_itself_from_its_name(self):
        for svc in SERVICES.values():
            with self.subTest(svc=svc.slug):
                self.assertEqual(triage_rules(svc.name).service, svc.slug)

    def test_service_copy_never_trips_the_safety_halt(self):
        for svc in SERVICES.values():
            with self.subTest(svc=svc.slug):
                self.assertNotEqual(safety_screen(f"{svc.name}. {svc.blurb}")[0], "halt")

    def test_every_service_quotes_a_positive_band(self):
        for svc in SERVICES.values():
            with self.subTest(svc=svc.slug):
                q = quote(pin(triage_rules(svc.name), svc.slug))
                self.assertTrue(0 < q["low"] < q["high"])

    def test_pinned_site_keeps_service_but_not_safety(self):
        free = triage_rules("I smell gas by the stove")
        pinned = pin(free, "gas-line-installation")
        self.assertEqual((pinned.service, pinned.trade, pinned.hazard), ("gas-line-installation", "plumbing", "halt"))


class Geo(unittest.TestCase):
    def test_coast_to_coast(self):
        self.assertEqual(metro_for_zip("10001").name, "New York")
        self.assertEqual(metro_for_zip("98101").name, "Seattle")
        self.assertIsNone(metro_for_zip("59001"))   # Montana: not covered yet
        self.assertIsNone(metro_for_zip("abcde"))


class Matching(unittest.TestCase):
    def test_licence_filter_and_ranking(self):
        metro, at = locate("60614")
        ranked, excluded = match("electrical", metro.state, at)
        self.assertTrue(ranked and excluded)
        self.assertTrue(all("licence" in x["reason"] for x in excluded))
        self.assertEqual([c["score"] for c in ranked], sorted((c["score"] for c in ranked), reverse=True))

    def test_unlicensed_trade_takes_everyone(self):
        metro, at = locate("60614")
        self.assertEqual(match("handyman", metro.state, at)[1], [])

    def test_quote_is_ordered_and_urgency_costs_more(self):
        a, b = quote(triage_rules("faucet drip next week")), quote(triage_rules("burst pipe"))
        self.assertLess(a["low"], a["high"])
        self.assertLess(a["high"], b["high"])
        flat = quote(triage_rules("need a jump start"))
        self.assertLess(flat["low"], flat["high"])


class Plan(unittest.TestCase):
    def test_deterministic(self):
        self.assertEqual(plan("j1", "burst pipe", "10001", T0), plan("j1", "burst pipe", "10001", T0))

    def test_happy_path_shape(self):
        ev = plan("j2", "flat tire on the shoulder of the interstate", "75201", T0)
        ts = types(ev)
        self.assertEqual(ts[:3], ["received", "triaged", "safety_advice"])
        self.assertIn(ts[-1], ("completed", "escalated"))
        self.assertEqual([e.seq for e in ev], list(range(len(ev))))
        self.assertTrue(all(a.at <= b.at for a, b in zip(ev, ev[1:])))

    def test_halt_never_dispatches(self):
        self.assertEqual(types(plan("j3", "smell gas in kitchen", "10001", T0)),
                         ["received", "triaged", "safety_hold"])

    def test_out_of_coverage(self):
        self.assertEqual(types(plan("j4", "clogged drain", "59001", T0))[-1], "out_of_coverage")

    def test_site_pins_service_and_records_suggestion(self):
        ev = plan("j6", "toilet clogged and overflowing", "30303", T0, service="faucet-repair")
        tri = ev[1].data
        self.assertEqual((ev[0].data["site"], tri["service"], tri["suggested"]), ("faucet-repair", "faucet-repair", "clogged-toilet"))

    def test_vague_text_on_a_site_suggests_nothing(self):
        self.assertIsNone(plan("j7", "it's making a weird noise", "30303", T0, service="furnace-repair")[1].data["suggested"])

    def test_no_partners_escalates(self):
        self.assertEqual(types(plan("j5", "clogged drain", "10001", T0, network=()))[-1], "escalated")

    def test_some_jobs_need_a_second_offer(self):
        """Over many jobs the dispatcher sees declines and moves down the list."""
        runs = [types(plan(f"k{i}", "clogged drain", "10001", T0)) for i in range(40)]
        self.assertTrue(any(r.count("offered") > 1 for r in runs))
        self.assertTrue(any("assigned" in r for r in runs))


class Fold(unittest.TestCase):
    def test_status_advances_with_clock(self):
        ev = next(p for p in (plan(f"f{i}", "dead battery need a jump", "94103", T0) for i in range(20))
                  if "assigned" in types(p))
        at = {e.type: e.at for e in ev}
        self.assertEqual(fold(ev[0].job, ev, T0)["status"], "matching" if at["offered"] > T0 else "offering")
        self.assertEqual(fold(ev[0].job, ev, at["en_route"])["status"], "en_route")
        done = fold(ev[0].job, ev, at["completed"])
        self.assertEqual((done["status"], done["next"]), ("completed", None))
        self.assertEqual(done["provider"]["id"], ev[types(ev).index("assigned")].data["provider"])

    def test_ledger_roundtrip(self):
        import tempfile, pathlib
        with tempfile.TemporaryDirectory() as d:
            path = pathlib.Path(d) / "log.jsonl"
            Ledger(path).append(plan("r1", "burst pipe", "02134", T0))
            self.assertEqual(Ledger(path).events, plan("r1", "burst pipe", "02134", T0))


class Sites(unittest.TestCase):
    def test_every_service_page_renders_completely(self):
        for svc in SERVICES.values():
            with self.subTest(svc=svc.slug):
                html = render_service(svc)
                self.assertNotIn("{{", html)
                self.assertIn(f'data-service="{svc.slug}"', html)
                self.assertIn(f"<h1>{escape(svc.name)}</h1>", html)
                self.assertIn('"@type": "Service"', html)

    def test_hub_links_every_service(self):
        html = render_hub()
        self.assertTrue(all(f'href="/s/{s}"' in html for s in SERVICES))

    def test_catalog_doc_is_current(self):
        import pathlib
        doc = pathlib.Path(__file__).resolve().parent.parent / "CATALOG.md"
        self.assertEqual(doc.read_text(), catalog_markdown(), "run: python3 -m relay catalog")

    def test_static_export_is_self_contained(self):
        import tempfile, pathlib
        with tempfile.TemporaryDirectory() as d:
            dist = pathlib.Path(d)
            manifest = build(dist, "https://api.example")
            self.assertEqual(len(manifest), len(SERVICES))
            for m in manifest:
                site = dist / m["path"]
                self.assertTrue(all((site / f).is_file() for f in ("index.html", "site.css", "app.js")))
                html = (site / "index.html").read_text()
                self.assertIn('data-api="https://api.example"', html)
                for href in re.findall(r'href="\.\./([^"/]+)/"', html):     # sibling links resolve
                    self.assertTrue((dist / href / "index.html").is_file(), href)
            self.assertFalse((dist / "sitemap.xml").exists())

    def test_domain_export_writes_hosts_and_sitemap(self):
        import tempfile, pathlib
        with tempfile.TemporaryDirectory() as d:
            manifest = build(pathlib.Path(d), "https://api.example", domain="relay.example")
            self.assertEqual(manifest[0]["host"], f"{manifest[0]['slug']}.relay.example")
            self.assertEqual((pathlib.Path(d) / "sitemap.xml").read_text().count("<loc>"), len(SERVICES) + 1)


class Http(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        import os
        os.environ["RELAY_QUIET"] = "1"
        cls.srv = ThreadingHTTPServer(("127.0.0.1", 0), make_app(Ledger(), minute=0.0))
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()
        cls.base = f"http://127.0.0.1:{cls.srv.server_port}"

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()

    def call(self, path, body=None):
        req = urllib.request.Request(self.base + path, data=None if body is None else json.dumps(body).encode(),
                                     headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req) as r:
                return r.status, r.read()
        except urllib.error.HTTPError as e:
            return e.code, e.read()

    def test_pages_and_catalog(self):
        for path in ("/", "/ops", "/s/burst-pipe-repair", "/static/app.js", "/static/site.css"):
            with self.subTest(path=path):
                self.assertEqual(self.call(path)[0], 200)
        self.assertEqual(self.call("/s/not-a-service")[0], 404)
        code, body = self.call("/api/services")
        self.assertEqual((code, len(json.loads(body))), (200, len(SERVICES)))

    def test_subdomain_routes_to_its_microsite(self):
        req = urllib.request.Request(self.base + "/", headers={"Host": "ev-charger-installation.relay.example"})
        with urllib.request.urlopen(req) as r:
            self.assertIn('data-service="ev-charger-installation"', r.read().decode())

    def test_microsite_request_is_pinned(self):
        code, body = self.call("/api/requests", {"text": "it's making a weird noise", "zip": "77002", "service": "furnace-repair"})
        job = json.loads(body)
        self.assertEqual((code, job["service"], job["site"]), (201, "furnace-repair", "furnace-repair"))
        self.assertEqual(self.call("/api/requests", {"text": "help me", "zip": "77002", "service": "nope"})[0], 400)

    def test_api_allows_cross_origin_sites(self):
        with urllib.request.urlopen(self.base + "/api/services") as r:
            self.assertEqual(r.headers["Access-Control-Allow-Origin"], "*")
        req = urllib.request.Request(self.base + "/api/requests", method="OPTIONS")
        with urllib.request.urlopen(req) as r:
            self.assertEqual(r.status, 204)

    def test_submit_and_track(self):
        code, body = self.call("/api/requests", {"text": "toilet clogged and overflowing", "zip": "30303"})
        job = json.loads(body)
        self.assertEqual((code, job["trade"]), (201, "plumbing"))
        code, body = self.call(f"/api/jobs/{job['id']}")
        self.assertIn(json.loads(body)["status"], ("completed", "escalated"))   # minute=0 ⇒ instant
        self.assertIn(job["id"], [j["id"] for j in json.loads(self.call("/api/ops")[1])["jobs"]])

    def test_rejects_bad_input(self):
        self.assertEqual(self.call("/api/requests", {"text": "x", "zip": "10001"})[0], 400)
        self.assertEqual(self.call("/api/requests", {"text": "burst pipe", "zip": "1"})[0], 400)
        self.assertEqual(self.call("/api/jobs/nope")[0], 404)


if __name__ == "__main__":
    unittest.main()
