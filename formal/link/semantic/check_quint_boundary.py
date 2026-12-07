#!/usr/bin/env python3
"""Additive source-bound Quint boundary gate. Existing audits remain mandatory."""
from pathlib import Path
import subprocess
import sys
import tomllib

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
LEAN = ROOT / "formal/lean"
MODULES = ("BizKitQuintAssistantBoundary", "BizKitQuintAssistantSourceText",
           "BizKitQuintAssistantBoundaryCertified")


def run(*args, cwd=ROOT):
    print("+", " ".join(map(str, args)), flush=True)
    subprocess.run(list(map(str, args)), cwd=cwd, check=True)


def main():
    config = tomllib.loads((LEAN / "lakefile.toml").read_text())
    if not set(MODULES) <= set(config["defaultTargets"]) & {lib["name"] for lib in config["lean_lib"]}:
        raise SystemExit("boundary modules escaped default proof inventory")
    run(sys.executable, "-I", HERE / "embed_quint_boundary.py", "--check")
    run(sys.executable, "-I", HERE / "test_quint_boundary_embedding.py")
    run("lake", "build", MODULES[-1], cwd=LEAN)
    run("lake", "env", "lean", ROOT / "formal/link/lean/AssistantBoundaryControls.lean", cwd=LEAN)
    print("PASS: exact-source Quint selection/obligation boundary; action-body correspondence remains reviewed")
    # All three default modules are freshly replayed and compiled-axiom audited
    # in the existing all-default hosted shards; this targeted gate is additive.


if __name__ == "__main__":
    main()
