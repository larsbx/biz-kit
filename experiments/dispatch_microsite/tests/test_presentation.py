"""Theme resources, served markup and both static layouts."""
import unittest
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
            self.assertIn(fragment, html)
            self.assertIn(fragment, render_hub())
            self.assertIn(fragment, render_service(next(iter(SERVICES.values()))))
            self.assertIn("connect-src 'none'", html)
            self.assertIn("form-action 'none'", html)
            self.assertNotIn('id="form"', html)
