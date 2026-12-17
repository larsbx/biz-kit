"""Build a fictional, static-only preview. No network access or Relay services."""
import hashlib
import json
from pathlib import Path, PurePosixPath
import shutil
import sys
import tarfile

ROOT = Path(__file__).resolve().parent
ARCHIVES = {"cartography.tar.gz", "leaflet.tar.gz", "maplibre.tar.gz"}

def stage_map_assets(out, root=ROOT / "map-assets"):
    """Unpack only exact, manifest-attested local files; never extract arbitrary paths."""
    manifest = json.loads((root / "manifest.json").read_text())
    for name, record in manifest.items():
        path = PurePosixPath(name)
        if path.is_absolute() or ".." in path.parts or not (
            name == "map-data.js" or path.parts[:2] in {("vendor", "maplibre"), ("vendor", "leaflet")}
        ):
            raise ValueError(f"Unapproved map asset: {name}")
        if record["archive"] not in ARCHIVES or not 0 < record["bytes"] <= 1_000_000:
            raise ValueError(f"Invalid asset descriptor: {name}")
    if sum(r["bytes"] for r in manifest.values()) > 3_000_000:
        raise ValueError("Map asset budget exceeded")
    staged = {}
    for archive in sorted(ARCHIVES):
        expected = {name for name, record in manifest.items() if record["archive"] == archive}
        with tarfile.open(root / archive, "r:gz") as bundle:
            members = bundle.getmembers()
            if {m.name for m in members} != expected or len(members) != len(expected):
                raise ValueError(f"Archive manifest mismatch: {archive}")
            for member in members:
                record = manifest[member.name]
                if not member.isfile() or member.size != record["bytes"]:
                    raise ValueError(f"Invalid member: {member.name}")
                data = bundle.extractfile(member).read()
                if hashlib.sha256(data).hexdigest() != record["sha256"]:
                    raise ValueError(f"Map asset digest mismatch: {member.name}")
                staged[member.name] = data
    for name, data in staged.items():
        dest = out / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(data)

def build(out):
    out.mkdir(parents=True, exist_ok=True)
    page = (ROOT / "index.html").read_text()
    fragment = (ROOT.parent / "templates/_track.html").read_text()
    assert page.count("<!-- TRACKER -->") == 1
    # Only the isolated preview receives fictional map data and playback.
    anchor = '    <p class="state-detail"'
    assert fragment.count(anchor) == 1
    fragment = fragment.replace(anchor, (ROOT / "tracking-map.html").read_text() + anchor)
    stage_map_assets(out)
    (out / "index.html").write_text(page.replace("<!-- TRACKER -->", fragment))
    for src in [*(ROOT / name for name in (
        "fixture.js", "preview.css", "tracking-map.js", "tracking-map.css", "map-provenance.json"
    )), *(ROOT.parent / "static").glob("*")]:
        if src.is_file():
            shutil.copyfile(src, out / src.name)

if __name__ == "__main__":
    build(Path(sys.argv[1]))
