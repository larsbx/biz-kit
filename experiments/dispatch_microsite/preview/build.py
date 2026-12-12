"""Build a fictional, static-only preview; no Relay services."""
from pathlib import Path
import shutil
import sys
root = Path(__file__).resolve().parent
out = Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
page = (root / "index.html").read_text()
assert page.count("<!-- TRACKER -->") == 1
(out / "index.html").write_text(page.replace("<!-- TRACKER -->", (root.parent / "templates/_track.html").read_text()))
for src in [root / "fixture.js", root / "preview.css", *(root.parent / "static").glob("*")]:
    if src.is_file():
        shutil.copyfile(src, out / src.name)
