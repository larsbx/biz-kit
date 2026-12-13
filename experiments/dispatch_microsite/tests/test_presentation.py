"""Theme resources, served markup and both static layouts."""
import unittest
import hashlib
import json
import shutil
from preview.build import stage_map_assets
import subprocess
import sys
from html.parser import HTMLParser
from pathlib import Path
from tempfile import TemporaryDirectory

from relay.sites import build, ASSETS, ROOT, render_hub, render_service
from relay.services import SERVICES

class Markup(HTMLParser):
    def __init__(self):
        super().__init__()
        self.ids = []
        self.assets = []
    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if "id" in a:
            self.ids.append(a["id"])
        if tag == "script" and "src" in a:
            self.assets.append(a["src"])
        if tag == "link" and a.get("rel") == "stylesheet":
            self.assets.append(a["href"])

class PresentationTests(unittest.TestCase):
    def test_canonical_resources(self):
        canonical = ROOT.parent.parent / "desktop/ui/lib"
        for name in ("components.css", "components.js", "presentation.css", "presentation.js"):
            self.assertEqual((canonical / name).read_bytes(), (ROOT / "static" / name).read_bytes())

    def test_tracker_ids_and_asset_references(self):
        for html in [render_hub(), *(render_service(s) for s in SERVICES.values())]:
            p = Markup()
            p.feed(html)
            self.assertEqual(len(p.ids), len(set(p.ids)))
            self.assertTrue({"track", "t-id", "t-status", "t-next", "t-steps", "t-banners",
                             "t-trade", "t-quote", "t-pro", "t-eta", "t-trace", "availability", "decision-history", "state-detail"} <= set(p.ids))
            self.assertEqual(set(p.assets), {"/static/" + a for a in ASSETS if a != "components.js"})
        self.assertIn('from "./components.js"', (ROOT / "static/app.js").read_text())

    def test_static_copy_parity(self):
        with TemporaryDirectory() as tmp:
            for domain in (None, "fictional.invalid"):
                out = Path(tmp) / ("relative" if domain is None else "domain")
                manifest = build(out, "https://fictional.invalid", domain)
                for dest in [out, *(out / m["slug"] for m in manifest)]:
                    for name in ASSETS:
                        self.assertEqual((dest / name).read_bytes(), (ROOT / "static" / name).read_bytes())

    def test_shared_tracker_preview(self):
        with TemporaryDirectory() as tmp:
            subprocess.run([sys.executable, str(ROOT / "preview/build.py"), tmp], check=True)
            html = (Path(tmp) / "index.html").read_text()
            fragment = (ROOT / "templates/_track.html").read_text()
            map_section = (ROOT / "preview/tracking-map.html").read_text()
            self.assertIn(fragment, html.replace(map_section, ""))
            self.assertIn(map_section, html)
            self.assertNotIn('id="tracking-map"', render_hub())
            self.assertNotIn('id="tracking-map"', render_service(next(iter(SERVICES.values()))))
            self.assertIn(fragment, render_hub())
            self.assertIn(fragment, render_service(next(iter(SERVICES.values()))))
            self.assertIn("connect-src 'none'", html)
            self.assertIn("form-action 'none'", html)
            self.assertNotIn('id="form"', html)


    def test_map_assets_manifest_and_offline_boundary(self):
        root = ROOT / "preview/map-assets"
        manifest = json.loads((root / "manifest.json").read_text())
        with TemporaryDirectory() as tmp:
            out = Path(tmp) / "built"
            subprocess.run([sys.executable, str(ROOT / "preview/build.py"), str(out)], check=True)
            for name, record in manifest.items():
                data = (out / name).read_bytes()
                self.assertEqual(len(data), record["bytes"])
                self.assertEqual(hashlib.sha256(data).hexdigest(), record["sha256"])
            source = (out / "map-provenance.json").read_text()
            self.assertIn("OpenStreetMap contributors", source)
            self.assertIn("ODbL 1.0", source)
            self.assertIn("maplibre-gl@5.10.0", source)
            self.assertIn("leaflet@1.9.4", source)
            html = (out / "index.html").read_text()
            self.assertIn("worker-src 'self'", html)
            self.assertIn("connect-src 'none'", html)
            self.assertNotIn("unsafe-eval", html)
            self.assertNotIn('id="form"', html)

            # A forged digest rejects the whole asset staging before any outputs.
            corrupted = Path(tmp) / "corrupted"
            shutil.copytree(root, corrupted)
            manifest["map-data.js"]["sha256"] = "0" * 64
            (corrupted / "manifest.json").write_text(json.dumps(manifest))
            refused = Path(tmp) / "refused"
            with self.assertRaisesRegex(ValueError, "digest mismatch"):
                stage_map_assets(refused, corrupted)
            self.assertFalse(refused.exists())
