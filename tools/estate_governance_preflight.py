#!/usr/bin/env python3
"""Execute exact, upstream-owned governance checks; never grant live authority."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import tomllib

from verify_estate_integration_pin import ROOT, REPO, digest, git, load_pin, require, verify_checkout

REQUIRED = {
    "kernel/audit_estate_registry.py",
    "kernel/integration_programme.py",
    "policy/estate-registry.toml",
}
DECISION = re.compile(r"docs/decisions/DR-\d{4}-[a-z0-9-]+\.md\Z")
HEX = re.compile(r"[0-9a-f]{64}\Z")
OID = re.compile(r"[0-9a-f]{40}\Z")


def strict_json(raw):
    def unique(pairs):
        out = {}
        for key, value in pairs:
            require(key not in out, "duplicate JSON key")
            out[key] = value
        return out
    return json.loads(raw, object_pairs_hook=unique)


def extract_audit_sources(checkout, destination, root=ROOT):
    """Only materialize whitelisted regular Git blobs after complete pin verification."""
    verify_checkout(checkout, root)
    pin = load_pin(root)
    audit = strict_json((root / "auditor-pin.json").read_bytes())
    require(isinstance(audit, dict) and set(audit) == {"schema", "files"}
            and audit["schema"] == "biz-kit.estate-auditor-pin.v1", "invalid audit pin")
    files = audit["files"]
    require(isinstance(files, dict) and REQUIRED <= files.keys(), "incomplete audit pin")
    decisions = set(files) - REQUIRED
    require(all(DECISION.fullmatch(path) for path in decisions), "unexpected audit path")
    # The decision inventory itself must be complete at this source revision.
    tree = git(checkout, "ls-tree", "-r", "--name-only", pin["commit"], "docs/decisions").decode().splitlines()
    require(decisions == {path for path in tree if DECISION.fullmatch(path)},
            "incomplete decision inventory")
    expected = {**files, **{row["path"]: row["sha256"] for row in pin["files"].values()}}
    verified = {}
    for path, sha in expected.items():
        require(isinstance(sha, str) and HEX.fullmatch(sha), "invalid audit digest")
        entry = git(checkout, "ls-tree", pin["commit"], "--", path).decode().split("\t", 1)
        require(len(entry) == 2 and entry[1].rstrip("\n") == path and
                re.fullmatch(r"100644 blob [0-9a-f]{40}", entry[0]), "not a regular pinned blob")
        raw = git(checkout, "cat-file", "blob", f"{pin['commit']}:{path}")
        require(digest(raw) == sha, f"auditor source mismatch: {path}")
        verified[path] = raw
    for path, raw in verified.items():
        target = destination / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(raw)
    return pin


def screen_release_source(registry, repository, revision):
    """A historical declaration is never a verified signed stage or a release permit."""
    require(isinstance(repository, str) and re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repository),
            "repository must be OWNER/REPO")
    require(isinstance(revision, str) and OID.fullmatch(revision), "immutable commit required")
    rows = [row for row in registry["member"] if row["slug"] == repository]
    if len(rows) != 1:
        reason = "unregistered_repository"
    elif rows[0]["source_commit"] != revision:
        reason = "source_revision_mismatch"
    elif rows[0]["decided_by"] != "stated":
        reason = "position_not_adopted"
    elif rows[0]["stage"] == "archived":
        reason = "archived"
    elif rows[0]["stage"] not in ("stable", "frozen"):
        reason = "below_stable"
    else:
        reason = "signed_current_stage_unavailable"
    return {"repository": repository, "commit": revision, "status": "hold",
            "reason": reason, "authority": False}


def run_checks(checkout, root=ROOT, source=None):
    # No working-tree files or mutable upstream refs are executed.
    with tempfile.TemporaryDirectory(prefix="estate-audit-") as temp:
        destination = Path(temp)
        pin = extract_audit_sources(checkout, destination, root)
        def run(path, *args):
            return subprocess.check_output(
                [sys.executable, "-I", str(destination / path), *args],
                cwd=destination, timeout=30, text=True,
            )
        summary = json.loads(run("kernel/audit_estate_registry.py", "--json"))
        programme = run("kernel/integration_programme.py").strip()
        registry = tomllib.loads((destination / "policy/estate-registry.toml").read_text())
        report = {"schema": "biz-kit.estate-preflight.v1", "governance_commit": pin["commit"],
                  "governance_tree": pin["tree"], "registry": summary,
                  "programme": programme, "authority": False,
                  "registry_evidence": "historical_declarations_only"}
        if source is not None:
            report["production_screen"] = screen_release_source(registry, *source)
        return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--checkout", type=Path, help="local Git object store containing pinned revision")
    parser.add_argument("--production-source", nargs=2, metavar=("REPOSITORY", "COMMIT"),
                        help="screen a proposed production source; always refuse absent signed stage admission")
    args = parser.parse_args()
    try:
        pin = load_pin()
        if args.checkout:
            report = run_checks(args.checkout, source=args.production_source)
        else:
            with tempfile.TemporaryDirectory(prefix="estate-upstream-") as temp:
                git(temp, "init", "--bare", "-q")
                git(temp, "fetch", "--depth=1", "--no-tags", f"https://github.com/{REPO}.git", pin["commit"])
                report = run_checks(Path(temp), source=args.production_source)
        print(json.dumps(report, sort_keys=True, indent=2))
    except (ValueError, OSError, subprocess.SubprocessError) as exc:
        print(f"estate preflight refused: {exc}", file=sys.stderr)
        return 1
    return 1 if args.production_source else 0


if __name__ == "__main__":
    raise SystemExit(main())
