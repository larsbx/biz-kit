"""Inventory-only gate. No source file is claimed to have a UI mapping."""
import argparse
import json
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
INVENTORY = ROOT / "docs/contracts/ui-inventory-v1.json"
MODES = {"domain", "preview", "restricted", "read_only", "host", "external", "legacy"}
APP = re.compile(r"apps/([a-z][a-z0-9_]*)/mix\.exs\Z")


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON key: {key}")
        result[key] = value
    return result


def load(path):
    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_object)


def tracked_paths(root):
    raw = subprocess.check_output(["git", "ls-files", "-z"], cwd=root)
    return set(raw.decode("utf-8").split("\0")) - {""}


def expected_sources(paths, app):
    prefix = f"apps/{app}/"
    return {p for p in paths if p in {prefix + "mix.exs", prefix + "README.md"}
            or (p.startswith(prefix + "lib/") and p.endswith((".ex", ".exs")))}


def validate(data, paths):
    if not isinstance(data, dict) or set(data) != {"version", "baseline_revision", "applications"}:
        raise ValueError("invalid inventory keys")
    if type(data["version"]) is not int or data["version"] != 1:
        raise ValueError("unsupported inventory version")
    if not isinstance(data["baseline_revision"], str) or not re.fullmatch(r"[0-9a-f]{40}", data["baseline_revision"]):
        raise ValueError("invalid baseline revision")
    if not isinstance(data["applications"], list):
        raise ValueError("applications must be a list")
    expected = {m.group(1) for p in paths if (m := APP.fullmatch(p))}
    if not expected:
        raise ValueError("no umbrella applications found")
    seen = set()
    total = 0
    for row in data["applications"]:
        if not isinstance(row, dict) or set(row) != {"app", "disposition", "target", "mapping_status", "source_files"}:
            raise ValueError("invalid application keys")
        app = row["app"]
        if not isinstance(app, str) or app not in expected or app in seen:
            raise ValueError(f"unknown or duplicate application: {app}")
        seen.add(app)
        if not isinstance(row["disposition"], str) or row["disposition"] not in MODES:
            raise ValueError(f"{app}: invalid disposition")
        if not isinstance(row["target"], str) or not row["target"].strip():
            raise ValueError(f"{app}: missing target")
        if row["mapping_status"] != "pending":
            raise ValueError(f"{app}: V1 cannot attest implemented mappings")
        sources = row["source_files"]
        if not isinstance(sources, list) or not all(isinstance(p, str) for p in sources):
            raise ValueError(f"{app}: invalid source files")
        if sources != sorted(set(sources)):
            raise ValueError(f"{app}: duplicate or unsorted source files")
        want = expected_sources(paths, app)
        if set(sources) != want:
            raise ValueError(f"{app}: missing={sorted(want-set(sources))} extra={sorted(set(sources)-want)}")
        total += len(sources)
    if seen != expected:
        raise ValueError(f"missing applications: {sorted(expected-seen)}")
    return {"version": 1, "applications_inventoried": len(seen),
            "source_files_inventoried": total, "applications_pending_mapping": len(seen),
            "applications_attested_mapped": 0}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--require-complete", action="store_true",
                        help="refuse until actual mapping coverage can be attested")
    args = parser.parse_args()
    try:
        report = validate(load(INVENTORY), tracked_paths(ROOT))
        print(json.dumps(report, sort_keys=True))
        if args.require_complete and report["applications_pending_mapping"]:
            parser.exit(1, "UI mapping coverage is incomplete\n")
    except (ValueError, OSError, subprocess.CalledProcessError) as exc:
        parser.exit(1, f"UI inventory refused: {exc}\n")


if __name__ == "__main__":
    main()
