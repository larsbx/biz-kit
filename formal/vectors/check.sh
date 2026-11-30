#!/usr/bin/env bash
# Conformance-vector checks (formal/vectors/README.md).
#
# Usage: check.sh [--replay] <obligation id>... For each obligation with vector
# conformance in formal/registry.json (`--plan vectors`), the committed vector file must
# be byte-identical to what its generator writes now (`lake exe <generator…>`): nobody
# edits a vector to make code pass. Then the kernel check modules build, each proving
# `checkAll spec vectors = true` by decide +kernel. With --replay, leanchecker --fresh
# replays BizKitConformance, the environment that holds every such proof. Exit 1 on a stale
# file or a failed check, 2 on a usage error.
#
# Usage: check.sh --self-test. Builds formal/lean/BizKitVectorsSelfTest, whose
# kernel check of formal/vectors/toy.vec must pass, then checks copies of the
# toy file through the same theorem: the unchanged copy, and the toy's vectors
# repeated over three `vector_lines%` chunks, must pass; each copy that
# corrupts one record must be refuted, the elaborator evaluating `checkAll` on
# it to `false`. An error of any other kind (an import or elaboration error, a
# stuck reduction) is not a refutation. Two more kinds of control: a spec whose
# classes share a code is refuted even on a file without probes, and text that
# is not canonical is rejected by the tokenizer.
# Put the pinned Lean's bin directory first on PATH before calling this script.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)

usage() { echo "usage: $0 --self-test | [--replay] <obligation id>..." >&2; exit 2; }

if [[ ${1:-} != --self-test ]]; then
  replay=0
  [[ ${1:-} == --replay ]] && { replay=1; shift; }
  (( $# )) || usage
  plan=$(python3 -I "$here/../../scripts/formal_registry_audit.py" --root "$here/../.." --plan vectors) || exit 2
  scratch=$(mktemp -d "${RUNNER_TEMP:-/tmp}/bizkit-vectors.XXXXXX")
  trap 'rm -rf "$scratch"' EXIT
  cd "$here/../lean"
  modules=()
  for ob in "$@"; do
    line=$(awk -v ob="ob=$ob" '$1 == ob' <<<"$plan")
    [[ -n $line ]] || { echo "$ob has no vector conformance in formal/registry.json" >&2; exit 2; }
    unset row
    declare -A row=()
    for field in $line; do row[${field%%=*}]=${field#*=}; done
    IFS=, read -ra generator <<<"${row[generator]}"
    lake exe "${generator[@]}" >"$scratch/$ob.vec"
    if ! cmp -s "$scratch/$ob.vec" "$here/../../${row[vectors]}"; then
      echo "$ob: ${row[vectors]} is not what ${generator[*]} writes; regenerate it, never edit it" >&2
      exit 1
    fi
    modules+=("${row[kernel_module]}")
  done
  lake build $(printf '%s\n' "${modules[@]}" | sort -u)
  (( replay )) && lake env leanchecker --fresh --verbose BizKitConformance
  exit 0
fi
[[ $# -eq 1 ]] || usage

cd "$here/../lean"
lake build BizKitVectorsSelfTest
scratch=$(mktemp -d "${RUNNER_TEMP:-/tmp}/bizkit-vectors-self-test.XXXXXX")
trap 'rm -rf "$scratch"' EXIT

python3 -I -B - "$here/toy.vec" "$here/../lean/BizKitVectorFile.lean" "$scratch" <<'PY'
import re
import subprocess
import sys
from pathlib import Path

toy, scratch = Path(sys.argv[1]).read_text(), Path(sys.argv[3])
REFUTED = ("Tactic `decide` proved that the proposition", "is false")
TOKENS = ("is not single-space-separated tokens",)
NEWLINE = ("the file does not end with a newline",)


def swap(old, new):
    """The toy with its one occurrence of `old` replaced by `new`."""
    if toy.count(old) != 1:
        raise SystemExit(f"self-test: the toy no longer holds exactly one {old!r}")
    return toy.replace(old, new)


def records(text):
    """The number of lines the tokenizer keeps."""
    return sum(not line.startswith("#") for line in text.splitlines())


# The toy's vectors, renamed, repeated over at least three `vector_lines%` chunks.
sizes = re.findall(r"chunks (\d+) lines", Path(sys.argv[2]).read_text())
if len(sizes) != 1:
    raise SystemExit("self-test: BizKitVectorFile no longer holds one `chunks <n> lines`")
chunk, cut = int(sizes[0]), toy.index("vector ")
body = toy[cut:]
scaled = toy[:cut] + "".join(body.replace("vector v", f"vector r{r}v")
                             for r in range(3 * chunk // records(body)))
before, probe, after = scaled.rpartition("probe t t o o o u\n")
if records(before) < 2 * chunk:
    raise SystemExit("self-test: the scaled toy's last probe is not in its third chunk")

# At least one corruption per kind of record the kernel checks.
refuted = {
    "Verdict": swap("step claim k1 h2 => fence taken\n", "step claim k1 h2 => ok\n"),
    "PreVerdict": swap("pre claim k2 h1 => ok\n", "pre claim k2 h1 => fence taken\n"),
    "ControlVerdict": swap("step claim k1 h2 => ok\n+ b k1 h2\nprobe",
                           "step claim k1 h2 => fence taken\n+ b k1 h2\nprobe"),
    "UnfencedJudgedFenced": swap("pre claim k2 h2 => ok\n", "step claim k2 h2 => ok\n"),
    "UndecodableEvent": swap("step claim k1 h2 => fence taken\n",
                             "step claim k1 h2 => fence taken\nstep claim k3 h1 => ok\n"),
    "UnknownMode": swap("vector v0 guarded plain T0\n", "vector v0 fenced plain T0\n"),
    "LeadingAnnotation": swap("vector v0 guarded plain T0\n",
                              "vector v0 guarded plain T0\n+ b k1 h1\n"),
    "AddedLineDropped": swap("step claim k1 h1 => ok\n+ b k1 h1\n", "step claim k1 h1 => ok\n"),
    "RemovedLineDropped": swap("- b k2 h2\n", ""),
    "ProbeVerdict": swap("probe o t o o o u\n", "probe o o o o o u\n"),
    "ProbeShort": swap("probe t t o o o u\n", "probe t t o o o\n"),
    "SecondProbe": swap("probe o t o o o u\n", "probe o t o o o u\nprobe o o o o o u\n"),
    "Invariant": swap("inv false true\n", "inv true true\n"),
    "SecondInvariant": swap("inv true true\n", "inv true false\n"),
    "FinalLineDropped": swap("inv false true\nb k1 h1\n", "inv false true\n"),
    "FinalLineAdded": swap("inv true true\nb k1 h2\n", "inv true true\nb k1 h2\nb k2 h2\n"),
    "AlphabetOrder": swap("alpha T0 claim k1 h1\nalpha T0 claim k1 h2\n",
                          "alpha T0 claim k1 h2\nalpha T0 claim k1 h1\n"),
    "CodeTable": swap("code t fence taken\n", "code t fence unbound\n"),
    "UnknownInstance": swap("vector v2 guarded plain T0\n", "vector v2 guarded plain T2\n"),
    "StrayLine": swap("step release k2 => domain unbound\n",
                      "step release k2 => domain unbound\nnote stray\n"),
    "UnknownKind": swap("step claim k1 h2 => fence taken\n", "stop claim k1 h2 => fence taken\n"),
    "EndArity": swap("end\nvector v1 ", "end x\nvector v1 "),
    "VectorArity": swap("vector v0 guarded plain T0\n", "vector v0 guarded plain T0 x\n"),
    "Truncated": toy[:toy.rindex("end\n")],
    "NoVectors": toy[:cut],
    "ScaledLastProbe": before + probe.replace("t t", "o t") + after,
}
controls = {name: ("toySpec", text, REFUTED) for name, text in refuted.items()}
shared = "".join(line for line in toy.replace("code t ", "code o ").replace("code u ", "code o ")
                 .splitlines(keepends=True) if not line.startswith("probe "))
controls["SharedCodes"] = ("sharedCodesSpec", shared, REFUTED)
not_canonical = {
    "DoubleSpace": (swap("step release k1 => ok\n", "step release k1  => ok\n"), TOKENS),
    "Tab": (swap("step release k1 => ok\n", "step release k1\t=> ok\n"), TOKENS),
    "BlankLine": (swap("end\nvector v1 ", "end\n\nvector v1 "), TOKENS),
    "CarriageReturns": (toy.replace("\n", "\r\n"), TOKENS),
    "NoFinalNewline": (toy.removesuffix("\n"), NEWLINE),
}
controls |= {name: ("toySpec", text, expected) for name, (text, expected) in not_canonical.items()}


def check(name, spec, text):
    """Lean's output and exit status on `checkAll spec <text> = true := by decide +kernel`."""
    (scratch / f"{name}.vec").write_bytes(text.encode())
    source = scratch / f"{name}.lean"
    source.write_text("import BizKitVectorsSelfTest\n"
                      "theorem self_test_control : BizKitVectors.checkAll "
                      f"BizKitVectorsSelfTest.{spec} (vector_lines% \"{name}.vec\") = true := "
                      "by decide +kernel\n")
    result = subprocess.run(["lake", "env", "lean", str(source)], text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    return result.stdout, result.returncode


for name, text in {"Toy": toy, "Scaled": scaled}.items():
    out, status = check(name, "toySpec", text)
    if status or out.strip():
        raise SystemExit(f"self-test: {name} is not accepted (exit {status}):\n{out}")
    print(f"self-test: accepted: {name} ({records(text)} records)")
for name, (spec, text, expected) in controls.items():
    out, status = check(name, spec, text)
    if status == 0 or not all(message in out for message in expected):
        raise SystemExit(f"self-test: {name} was not rejected as expected (exit {status}):\n{out}")
    print(f"self-test: rejected: {name}")
PY
