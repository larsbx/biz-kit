#!/usr/bin/env python3
"""Additive, exact-source I6 action-body certificate and independent controls."""
import importlib.util
from pathlib import Path
import subprocess
import sys
import tempfile
import tomllib

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
LEAN = ROOT / "formal/lean"
MODULES = (
    "BizKitQuintAssistantBodyParser",
    "BizKitQuintAssistantBodyAST",
    "BizKitQuintAssistantBodyExtract",
    "BizKitQuintAssistantBodyBinding",
    "BizKitQuintAssistantBodyTokens",
    "BizKitQuintAssistantBodyReceipts",
    "BizKitQuintAssistantBodySemantics",
    "BizKitQuintAssistantBodyCertified",
)
spec = importlib.util.spec_from_file_location("proof_ci", LEAN / "proof_ci.py")
policy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(policy)


def run(*args, cwd=ROOT):
    print("+", " ".join(map(str, args)), flush=True)
    subprocess.run(list(map(str, args)), cwd=cwd, check=True)


def main():
    # No change to the existing inventory policy, pinned archive, allowed
    # axioms, model, link-stage registry, or independent model/replay gates.
    inventory = tomllib.loads((LEAN / "lakefile.toml").read_text())
    if not set(MODULES) <= set(inventory["defaultTargets"]) & {
            lib["name"] for lib in inventory["lean_lib"]}:
        raise SystemExit("body certificate escaped default proof inventory")
    run(sys.executable, "-I", HERE / "embed_quint_boundary.py", "--check")
    run("lean", "--version", cwd=LEAN)
    run("lake", "build", MODULES[-1], cwd=LEAN)
    run("lake", "env", "lean", ROOT / "formal/link/lean/AssistantBodyControls.lean", cwd=LEAN)
    # Also retain the full default-target shard policy. This job explicitly
    # checks these modules with the identical fresh replay and audit tools.
    with tempfile.TemporaryDirectory(prefix="bizkit-quint-body-audit-") as tmp:
        audit = Path(tmp) / "audit"
        run("git", "clone", "--quiet", "--depth", "1", "--branch", "v0.1.2",
            "https://github.com/leanprover-community/axiom-audit.git", audit)
        actual = subprocess.check_output(
            ["git", "-C", audit, "rev-parse", "HEAD"], text=True).strip()
        if actual != policy.AUDIT_SHA:
            raise SystemExit("wrong axiom-audit commit")
        print("Verified axiom-audit commit:", actual, flush=True)
        (audit / "lean-toolchain").write_bytes((LEAN / "lean-toolchain").read_bytes())
        run("lake", "build", cwd=audit)
        for module in MODULES:
            run("lake", "env", "leanchecker", "--fresh", "--verbose", module, cwd=LEAN)
            run("lake", "env", audit / ".lake/build/bin/axiom-audit",
                "--root", module, "--allow", policy.ALLOW, cwd=LEAN)
    print("PASS: exact-source Quint bodies, semantic substitutions, fresh replay and compiled axiom audit of",
          len(MODULES), "new proof modules", flush=True)


if __name__ == "__main__":
    main()
