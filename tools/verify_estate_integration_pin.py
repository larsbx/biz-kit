#!/usr/bin/env python3
"""Read-only consumer pin verification; never executes upstream code."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1] / "apps/task_core/priv/estate_integration"
REPO = "larsbx/estate-governance"
FILES = {"programme.json", "blueprint.json", "SOP.md", "evidence-protocol.md"}


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def load_pin(root=ROOT):
    def keys(pairs):
        result = {}
        for key, value in pairs:
            require(key not in result, "duplicate pin key")
            result[key] = value
        return result
    pin = json.loads((root / "source-pin.json").read_text(), object_pairs_hook=keys)
    require(set(pin) == {"schema", "repository", "commit", "tree", "files"}, "unexpected pin fields")
    require(pin["schema"] == "estate.integration-consumer-pin.v1" and pin["repository"] == REPO,
            "wrong source identity")
    require(all(isinstance(pin[k], str) and re.fullmatch(r"[0-9a-f]{40}", pin[k])
                for k in ("commit", "tree")), "unpinned Git identity")
    require(set(pin["files"]) == FILES, "incomplete source set")
    for name, row in pin["files"].items():
        require(set(row) == {"path", "sha256"} and row["path"] == f"policy/integration/{name}",
                "wrong source path")
        require(digest((root / name).read_bytes()) == row["sha256"], "local pinned bytes differ")
    return pin


def git(checkout, *args):
    return subprocess.check_output(["git", "--no-replace-objects", "-C", str(checkout), *args],
                                   stderr=subprocess.PIPE, timeout=90)


def verify_checkout(checkout, root=ROOT):
    pin = load_pin(root)
    revision = pin["commit"]
    require(git(checkout, "rev-parse", f"{revision}^{{commit}}").decode().strip() == revision,
            "wrong commit")
    require(git(checkout, "rev-parse", f"{revision}^{{tree}}").decode().strip() == pin["tree"],
            "wrong Git tree")
    for name, row in pin["files"].items():
        source = git(checkout, "cat-file", "blob", f"{revision}:{row['path']}")
        require(source == (root / name).read_bytes() and digest(source) == row["sha256"],
                f"upstream file mismatch: {name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--checkout", type=Path, help="already fetched local Git object store")
    args = parser.parse_args()
    pin = load_pin()
    if args.checkout:
        verify_checkout(args.checkout)
    else:
        with tempfile.TemporaryDirectory(prefix="estate-integration-") as path:
            git(path, "init", "--bare", "-q")
            git(path, "fetch", "--depth=1", "--no-tags", "https://github.com/" + REPO + ".git", pin["commit"])
            verify_checkout(Path(path))
    print("Verified pinned source commit, tree and all four exact source files; no adoption.")


if __name__ == "__main__":
    main()
