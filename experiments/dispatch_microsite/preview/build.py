"""Build a fictional, static-only preview; no Relay services."""
from pathlib import Path
import shutil
import sys
root = Path(__file__).resolve().parent
out = Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
for src in [root / "index.html", root / "fixture.js", *(root.parent / "static").glob("*")]:
    if src.is_file():
        shutil.copyfile(src, out / src.name)
