#!/usr/bin/env python3
"""Embed exact pinned ASCII source; no parser or semantic code in generator."""
import argparse
import hashlib
import importlib.util
import json
import re
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
SOURCE = "formal/quint/obligations/task_host_assistant.qnt"
OUTPUT = "formal/lean/BizKitQuintAssistantSourceText.lean"
spec = importlib.util.spec_from_file_location("pins", HERE / "check_pins.py")
pins = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pins)


def generate(root):
    manifest = json.loads((root / "formal/link/semantic/source_pins.json").read_text(),
                          object_pairs_hook=pins.unique)
    if manifest["schema"] != "bizkit-restricted-correspondence-source-pins/v1":
        raise ValueError("source pins schema")
    pins.check(root, manifest["git_blob_sha1"], pins.REQUIRED)
    raw = (root / SOURCE).read_bytes()
    source = raw.decode("ascii")
    if any(not (32 <= ord(c) <= 126 or c == "\n") for c in source):
        raise ValueError("unsupported source encoding")
    rows = source.split("\n")
    assert "\n".join(rows).encode("ascii") == raw
    decls = [i for i, row in enumerate(rows)
             if re.match(r"^  (const|val|pure def|var|action) ", row)]
    tail = next(i for i, row in enumerate(rows) if row == "}")
    cuts = [0, *decls, tail, len(rows)]
    parts = [rows[a:b] for a, b in zip(cuts, cuts[1:])]
    if [r for part in parts for r in part] != rows:
        raise ValueError("partition lost source lines")
    lines = ["import BizKitQuintAssistantBoundary", "",
             "-- Generated exact source lines, no AST. SHA256 " + hashlib.sha256(raw).hexdigest(),
             "namespace BizKitQuintAssistantSourceText", "open BizKitQuintAssistantBoundary"]
    for i, part in enumerate(parts):
        lines.append("def part" + str(i) + " : List String := [\n  " +
                     ",\n  ".join(json.dumps(row) for row in part) + "\n]")
    last = len(parts) - 1
    lines.append("def input : Input := ⟨part0, [" +
                 ", ".join("part" + str(i) for i in range(1,last)) +
                 "], part" + str(last) + "⟩")
    lines.append("def rows : List String := input.rows")
    # Kernel checks each independent lex/parse receipt; generator supplies no AST.
    for i in range(len(parts)):
        expr = ("headOK part0" if i == 0 else
                "tailOK part" + str(i) if i == last else
                "declOK " + str(i-1) + " part" + str(i))
        lines += ["set_option maxRecDepth 4096 in", "set_option maxHeartbeats 2000000 in",
                  "theorem checked" + str(i) + " : " + expr + " = true := by decide +kernel"]
    lines += ["theorem input_checked : checkInput input = true := by",
              "  simp only [checkInput, input, checkDecls, " +
              ", ".join("checked" + str(i) for i in range(len(parts))) +
              ", Bool.true_and, Nat.reduceAdd, names, List.length, BEq.beq, decide_true]",
              "end BizKitQuintAssistantSourceText", ""]
    return "\n".join(lines).encode("utf-8")


def check(root):
    p = root / OUTPUT
    if p.resolve() != root.resolve() / OUTPUT or not p.is_file() or p.read_bytes() != generate(root):
        raise ValueError("missing, stale or substituted embedded Quint input")

if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__)
    mode = ap.add_mutually_exclusive_group(required=True)
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--write", action="store_true")
    if ap.parse_args().check:
        check(ROOT)
        print("PASS: exact pinned Quint source embedded")
    else:
        (ROOT / OUTPUT).write_bytes(generate(ROOT))
