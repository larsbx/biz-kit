"""Schema-level UI coverage gate (Refs #460, wave 0: completes U1).

Every discovered schema must be classified; nothing is attested as mapped.

Two discovery sources, both deterministic:

* event types: docs/contracts/ui-event-schemas-v1.json, the committed export
  of CoopSubstrate.Protocol.TypeRegistry (scripts/ui_contract/registry_export.exs;
  the UI descriptor workflow regenerates it and fails on any difference).
  Each type is an admitted action; each payload field is classified.
* schema modules: a source scan of tracked apps/*/lib/**/*.ex for Ash
  resources, Ecto schemas, structs and OpenAPI schemas. A shape belongs to the
  module whose body it is in (mix format indentation). This is a review queue,
  not field extraction: per-field module coverage arrives with each adapter.

Applications with neither are listed too: their contracts (wire decoders,
plain maps, external services) need a domain-owned adapter or a reasoned
exclusion, so an app cannot pass by having nothing the scan recognizes.

Statuses: "pending" (not yet mapped) or "excluded" (requires a reason).
"mapped" is refused until descriptor bindings exist (wave 1). New, removed or
changed schemas, stale entries, duplicates, unknown keys and unknown versions
are refused.

    python scripts/ui-schema-coverage.py                    # check, print report
    python scripts/ui-schema-coverage.py --write            # reconcile, keep statuses
    python scripts/ui-schema-coverage.py --require-complete # refuses while pending
"""
import argparse
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SNAPSHOT = "docs/contracts/ui-event-schemas-v1.json"
COVERAGE = "docs/contracts/ui-schema-coverage-v1.json"
INVENTORY = "docs/contracts/ui-inventory-v1.json"
CONFIG = "config/config.exs"
REGISTRY = "apps/coop_substrate/lib/coop_substrate/protocol/type_registry.ex"
FIELD_TYPES = {"any", "bool", "bytes", "hash", "int", "pubkey", "string"}
STATUSES = {"pending", "excluded"}
APP = re.compile(r"apps/([a-z][a-z0-9_]*)/mix\.exs\Z")
SOURCE = re.compile(r"apps/([a-z][a-z0-9_]*)/lib/.+\.ex\Z")
DEFMODULE = re.compile(r"^( *)defmodule\s+([A-Z][\w.]*)\s+do\b")
SHAPES = {
    "ash_resource": re.compile(r"^( *)use\s+Ash\.Resource(?=[ \t]*(?:,|#|$))"),
    "ecto_schema": re.compile(r"^( *)(?:schema\s+\"[^\"]+\".*\bdo\b|embedded_schema\s+do\b)"),
    "struct": re.compile(r"^( *)defstruct\b"),
    "openapi_schema": re.compile(r"^( *)OpenApiSpex\.schema\("),
}
DOMAINS = re.compile(r"^config :coop_substrate, :domains,((?:\s+\w+: [A-Z][\w.]*,?)+)", re.M)
DOMAIN = re.compile(r"\w+: ([A-Z][\w.]*)")
MERGE = re.compile(r"Map\.merge\(([A-Z][\w.]*)\.event_types\(\)\)")


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate JSON key: {key}")
        result[key] = value
    return result


def load_text(text):
    return json.loads(text, object_pairs_hook=unique_object)


def keys(obj, want, where, optional=()):
    if not isinstance(obj, dict) or not set(want) <= set(obj) or set(obj) - set(want) - set(optional):
        raise ValueError(f"{where}: invalid keys")


def nonempty(value, where):
    if not isinstance(value, str) or not value.strip():
        raise ValueError(f"{where}: must be a non-empty string")


def tracked_paths(root):
    raw = subprocess.check_output(["git", "ls-files", "-z"], cwd=root)
    return set(raw.decode("utf-8").split("\0")) - {""}


def umbrella_apps(paths):
    apps = {m.group(1) for p in paths if (m := APP.fullmatch(p))}
    if not apps:
        raise ValueError("no umbrella applications found")
    return apps


# -- discovery ---------------------------------------------------------------

def registry_sources(registry_text, config_text):
    body = registry_text.split("defp core_types do", 1)
    if len(body) != 2:
        raise ValueError("TypeRegistry.core_types/0 not found")
    domains = DOMAINS.findall(config_text)
    if len(domains) != 1:
        raise ValueError(f"{CONFIG}: expected one `config :coop_substrate, :domains` list")
    return MERGE.findall(body[1].split("\n  end", 1)[0]) + DOMAIN.findall(domains[0])


def validate_snapshot(snap, apps, registry_text, config_text):
    keys(snap, {"version", "sources", "event_types"}, "event schema snapshot")
    if type(snap["version"]) is not int or snap["version"] != 1:
        raise ValueError("unsupported event schema snapshot version")
    if snap["sources"] != registry_sources(registry_text, config_text):
        raise ValueError("snapshot sources differ from TypeRegistry.core_types/0 and the configured domains; re-export")
    out = {}
    for row in snap["event_types"]:
        keys(row, {"type", "app", "source", "required_roles", "disclosure_class", "stream", "fields"}, "event type")
        t = row["type"]
        nonempty(t, "event type")
        if t in out:
            raise ValueError(f"duplicate event type: {t}")
        if row["app"] not in apps:
            raise ValueError(f"{t}: unknown application {row['app']}")
        names = []
        for f in row["fields"]:
            keys(f, {"name", "type", "required"}, f"{t} field")
            nonempty(f["name"], f"{t} field")
            if f["type"] not in FIELD_TYPES or type(f["required"]) is not bool:
                raise ValueError(f"{t}.{f['name']}: unsupported field spec")
            names.append(f["name"])
        if len(names) != len(set(names)):
            raise ValueError(f"{t}: duplicate field")
        out[t] = {"app": row["app"], "fields": sorted(names)}
    if list(out) != sorted(out):
        raise ValueError("event types must be sorted")
    return out


def discover_modules(root, paths):
    found = {}
    for path in sorted(p for p in paths if SOURCE.fullmatch(p)):
        app = SOURCE.fullmatch(path).group(1)
        lines = (root / path).read_text(encoding="utf-8").splitlines()
        stack = []  # (indent, module name)
        for line in lines:
            if (m := DEFMODULE.match(line)):
                indent = len(m.group(1))
                while stack and stack[-1][0] >= indent:
                    stack.pop()
                stack.append((indent, m.group(2) if not stack else _nest(stack[-1][1], m.group(2))))
                continue
            for shape, rx in SHAPES.items():
                if (m := rx.match(line)):
                    indent = len(m.group(1))
                    owner = next((name for ind, name in reversed(stack) if ind == indent - 2), None)
                    if owner is None:
                        raise ValueError(f"{path}: {shape} outside a module body: {line.strip()[:60]}")
                    entry = found.setdefault(owner, {"app": app, "path": path, "shapes": set()})
                    if entry["path"] != path:
                        raise ValueError(f"module {owner} defined in {entry['path']} and {path}")
                    entry["shapes"].add(shape)
    return {k: {**v, "shapes": sorted(v["shapes"])} for k, v in sorted(found.items())}


def _nest(parent, name):
    # Elixir nests `defmodule Child` inside `defmodule Parent` as Parent.Child.
    return name if name.startswith(parent + ".") else f"{parent}.{name}"


# -- coverage ------------------------------------------------------------------

def check_status(entry, where):
    status = entry.get("status")
    if status == "mapped":
        raise ValueError(f"{where}: mapped requires a descriptor binding, not available in coverage V1")
    if status not in STATUSES:
        raise ValueError(f"{where}: invalid status {status!r}")
    if status == "excluded":
        nonempty(entry.get("reason"), f"{where}: excluded reason")
    elif "reason" in entry:
        raise ValueError(f"{where}: reason is only for excluded entries")


def schemaless(apps, events, modules):
    owned = {e["app"] for e in events.values()} | {m["app"] for m in modules.values()}
    return sorted(set(apps) - owned)


def validate_coverage(cov, events, modules, snapshot_sha, apps):
    keys(cov, {"version", "event_schema_snapshot_sha256", "event_types", "modules",
               "applications_without_discovered_schema"}, "coverage")
    if type(cov["version"]) is not int or cov["version"] != 1:
        raise ValueError("unsupported coverage version")
    if cov["event_schema_snapshot_sha256"] != snapshot_sha:
        raise ValueError("coverage is bound to a different event schema snapshot; run --write")
    seen = []
    for row in cov["event_types"]:
        keys(row, {"type", "app", "status", "fields"}, "coverage event type", optional={"reason"})
        t = row["type"]
        if t not in events:
            raise ValueError(f"stale event type: {t}")
        if row["app"] != events[t]["app"]:
            raise ValueError(f"{t}: owner changed to {events[t]['app']}")
        check_status(row, t)
        names = []
        for f in row["fields"]:
            keys(f, {"name", "status"}, f"{t} field", optional={"reason"})
            check_status(f, f"{t}.{f['name']}")
            names.append(f["name"])
        if names != events[t]["fields"]:
            raise ValueError(f"{t}: fields differ from schema (unclassified, stale, duplicate or unsorted)")
        seen.append(t)
    if seen != sorted(set(seen)):
        raise ValueError("duplicate or unsorted event types")
    if set(seen) != set(events):
        raise ValueError(f"unclassified event types: {sorted(set(events) - set(seen))}")
    seen = []
    for row in cov["modules"]:
        keys(row, {"module", "app", "path", "shapes", "status"}, "coverage module", optional={"reason"})
        m = row["module"]
        if m not in modules:
            raise ValueError(f"stale schema module: {m}")
        want = modules[m]
        if (row["app"], row["path"], row["shapes"]) != (want["app"], want["path"], want["shapes"]):
            raise ValueError(f"{m}: discovered {want['path']} {want['shapes']}, recorded {row['path']} {row['shapes']}")
        check_status(row, m)
        seen.append(m)
    if seen != sorted(set(seen)):
        raise ValueError("duplicate or unsorted modules")
    if set(seen) != set(modules):
        raise ValueError(f"unclassified schema modules: {sorted(set(modules) - set(seen))}")
    seen = []
    for row in cov["applications_without_discovered_schema"]:
        keys(row, {"app", "status"}, "schemaless application", optional={"reason"})
        check_status(row, row["app"])
        seen.append(row["app"])
    want = schemaless(apps, events, modules)
    if seen != want:
        raise ValueError(f"applications without discovered schema: recorded {seen}, discovered {want}")


def reconcile(old, events, modules, snapshot_sha, apps):
    """Coverage for the current discovery, keeping prior statuses and reasons."""
    def keep(prev, fresh):
        if prev and prev.get("status") in STATUSES:
            fresh["status"] = prev["status"]
            if "reason" in prev:
                fresh["reason"] = prev["reason"]
        return fresh
    old = old or {}
    prev_events = {r["type"]: r for r in old.get("event_types", [])}
    prev_modules = {r["module"]: r for r in old.get("modules", [])}
    ev = []
    for t, e in events.items():
        p = prev_events.get(t, {})
        pf = {f["name"]: f for f in p.get("fields", [])}
        ev.append(keep(p, {"type": t, "app": e["app"], "status": "pending",
                           "fields": [keep(pf.get(n), {"name": n, "status": "pending"}) for n in e["fields"]]}))
    mods = [keep(prev_modules.get(m), {"module": m, **v, "status": "pending"}) for m, v in modules.items()]
    prev_apps = {r["app"]: r for r in old.get("applications_without_discovered_schema", [])}
    bare = [keep(prev_apps.get(a), {"app": a, "status": "pending"}) for a in schemaless(apps, events, modules)]
    return {"version": 1, "event_schema_snapshot_sha256": snapshot_sha, "event_types": ev, "modules": mods,
            "applications_without_discovered_schema": bare}


def report(cov, inventory):
    apps = {a["app"]: a["disposition"] for a in inventory["applications"]}
    per = {a: {"disposition": d, "event_types": 0, "fields": 0, "modules": 0, "pending": 0, "excluded": 0, "mapped": 0}
           for a, d in apps.items()}
    for row in cov["event_types"]:
        r = per[row["app"]]
        r["event_types"] += 1
        r["fields"] += len(row["fields"])
        for e in [row, *row["fields"]]:
            r[e["status"]] += 1
    for row in cov["modules"]:
        r = per[row["app"]]
        r["modules"] += 1
        r[row["status"]] += 1
    total = {k: sum(r[k] for r in per.values()) for k in ("event_types", "fields", "modules", "pending", "excluded", "mapped")}
    for row in cov["applications_without_discovered_schema"]:
        per[row["app"]][row["status"]] += 1
        total[row["status"]] += 1
    no_schema = [r["app"] for r in cov["applications_without_discovered_schema"]]
    return {"version": 1, "totals": total, "applications_without_discovered_schema": no_schema, "applications": per}


def run(root, write=False):
    paths = tracked_paths(root)
    apps = umbrella_apps(paths)
    snap_bytes = (root / SNAPSHOT).read_bytes()
    snap_sha = hashlib.sha256(snap_bytes).hexdigest()
    events = validate_snapshot(load_text(snap_bytes.decode("utf-8")), apps,
                               (root / REGISTRY).read_text(encoding="utf-8"),
                               (root / CONFIG).read_text(encoding="utf-8"))
    modules = discover_modules(root, paths)
    cov_path = root / COVERAGE
    if write:
        old = load_text(cov_path.read_text(encoding="utf-8")) if cov_path.exists() else None
        cov = reconcile(old, events, modules, snap_sha, apps)
        cov_path.write_text(json.dumps(cov, indent=1) + "\n", encoding="utf-8")
    cov = load_text(cov_path.read_text(encoding="utf-8"))
    validate_coverage(cov, events, modules, snap_sha, apps)
    inventory = load_text((root / INVENTORY).read_text(encoding="utf-8"))
    if {a["app"] for a in inventory["applications"]} != apps:
        raise ValueError("UI inventory applications differ from the umbrella; reconcile it first")
    return report(cov, inventory)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--write", action="store_true", help="reconcile the coverage file with discovery")
    parser.add_argument("--require-complete", action="store_true", help="refuse while anything is pending")
    parser.add_argument("--summary", action="store_true", help="print totals only")
    args = parser.parse_args()
    try:
        rep = run(ROOT, write=args.write)
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as exc:
        parser.exit(1, f"UI schema coverage refused: {exc}\n")
    out = {k: v for k, v in rep.items() if k != "applications"} if args.summary else rep
    print(json.dumps(out, indent=1, sort_keys=True))
    if args.require_complete and rep["totals"]["pending"]:
        parser.exit(1, "UI schema coverage is incomplete\n")


if __name__ == "__main__":
    main()
