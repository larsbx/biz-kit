#!/usr/bin/env bash
# Conformance-vector checks (formal/vectors/README.md).
#
# Usage: check.sh [--replay] <obligation id>... For each obligation with vector
# conformance in formal/registry.json (`--plan vectors`), the generator (`lake exe
# <generator…>`) must write the same bytes twice, and the committed vector file must be
# byte-identical to them: nobody edits a vector to make code pass. Then the kernel check
# modules build, each proving `checkAll spec vectors = true` by decide +kernel, each module's
# imports built first and its own build within the sum of the max_kernel_seconds of every
# link it checks (a budget_override's, else the registry's: `kernel_seconds`); each such
# theorem (kernel_check.theorem) must rest on no axiom but propext and Quot.sound, the
# trusted base of checkAll_sound (no native_decide, no sorry, no Classical.choice), and
# must state `checkAll <spec> (vector_parts% "<file>" 50).flatten = true`, the spec named
# by the file's header and every vector of the committed file, in the parts of 50 vectors
# the kernel modules check (a pin compiled against the module; with other parts the two
# sides would not unfold to one literal). The kernel must refute three copies of each
# committed file: its first fenced verdict flipped to another class of its header, its
# first delta line dropped, its last `end` cut. Each control proves `checkAll <spec>
# <copy> = false` by decide +kernel, the spec named by the file's header, against the
# module that checks the file; a control that fails to prove it (accepted, or stuck)
# fails the check.
# With --replay, leanchecker --fresh replays BizKitConformance, which imports every vector
# library of formal/lean/proof_ci.py (none is a default target, so no CI shard replays
# one): the environment that holds every such proof. Exit 1 on a stale or
# nondeterministic file, a failed check, a kernel check over its budget, another axiom,
# another statement or an unrefuted control, 2 on a usage error.
#
# Usage: check.sh --self-test. Builds formal/lean/BizKitVectorsSelfTest, whose
# kernel check of formal/vectors/toy.vec must pass, whole and in `vector_parts%`
# parts that it proves are the file's lines, then checks copies of the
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
  modules=() controls=()
  for ob in "$@"; do
    line=$(awk -v ob="ob=$ob" '$1 == ob' <<<"$plan")
    [[ -n $line ]] || { echo "$ob has no vector conformance in formal/registry.json" >&2; exit 2; }
    unset row
    declare -A row=()
    for field in $line; do row[${field%%=*}]=${field#*=}; done
    IFS=, read -ra generator <<<"${row[generator]}"
    lake exe "${generator[@]}" >"$scratch/$ob.vec"
    lake exe "${generator[@]}" >"$scratch/$ob.again.vec"
    if ! cmp -s "$scratch/$ob.vec" "$scratch/$ob.again.vec"; then
      echo "$ob: ${generator[*]} writes other bytes on a second run" >&2
      exit 1
    fi
    if ! cmp -s "$scratch/$ob.vec" "$here/../../${row[vectors]}"; then
      echo "$ob: ${row[vectors]} is not what ${generator[*]} writes; regenerate it, never edit it" >&2
      exit 1
    fi
    modules+=("${row[kernel_module]}")
    controls+=("$ob ${row[vectors]} ${row[kernel_module]} ${row[kernel_theorem]}")
  done
  for module in $(printf '%s\n' "${modules[@]}" | sort -u); do
    budget=0 links=""
    while read -r line; do  # every link the module checks, requested or not
      unset row
      declare -A row=()
      for field in $line; do row[${field%%=*}]=${field#*=}; done
      [[ ${row[kernel_module]} == "$module" ]] || continue
      budget=$(( budget + row[kernel_seconds] ))
      links+="${links:+, }${row[ob]} ${row[kernel_seconds]} s"
    done <<<"$plan"
    lake build "+$module:deps"
    # The kernel check's own build, timed: a bound only on an unbuilt module (the vectors job keeps no .lake).
    start=${EPOCHREALTIME//[!0-9]/}
    lake build "$module"
    took=$(( ${EPOCHREALTIME//[!0-9]/} - start ))
    report="$module: the kernel check took $(( took / 1000000 )).$(( took % 1000000 / 100000 )) s"
    if (( took > budget * 1000000 )); then
      echo "$report, over its budget of $budget s ($links)" >&2
      exit 1
    fi
    echo "$report, within its budget of $budget s ($links)"
  done
  for control in "${controls[@]}"; do
    read -r ob vectors module theorem <<<"$control"
    mkdir -p "$scratch/controls/$ob"
    python3 -I -B - "$ob" "$here/../../$vectors" "$vectors" "$module" "$scratch/controls/$ob" "$theorem" <<'PY'
import os
import re
import subprocess
import sys
from pathlib import Path

ob, path, name, module, out, theorem = sys.argv[1], Path(sys.argv[2]), sys.argv[3], sys.argv[4], Path(sys.argv[5]), sys.argv[6]
ALLOWED = ("propext", "Quot.sound")
PART = 50  # vectors per kernel check: vector_parts% in each *Check module


def lean(source):
    """`lake env lean` on a file of source: its exit status and output."""
    result = subprocess.run(["lake", "env", "lean", str(source)], text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT)
    return result.returncode, result.stdout


axioms = out / "axioms.lean"
axioms.write_text(f"import {module}\n#print axioms {theorem}\n", encoding="utf-8")
status, printed = lean(axioms)
used = re.fullmatch(rf"'{re.escape(theorem)}' (?:does not depend on any axioms|depends on axioms: \[(.*)\])\s*",
                    printed)
if status or not used or set(filter(None, (used[1] or "").split(", "))) - set(ALLOWED):
    raise SystemExit(f"{ob}: {theorem} rests on axioms outside {', '.join(ALLOWED)} (exit {status}):\n{printed[-2000:]}")
text = path.read_text(encoding="utf-8")
lines = text.splitlines(keepends=True)
first = lines[0].split() if lines else []
spec = next((t.removeprefix("spec=") for t in first if t.startswith("spec=")), None)
classes = [line.split()[2:] for line in lines if line.startswith("code ")]
if not spec or len(classes) < 2:
    raise SystemExit(f"{ob}: {name} names no spec on its first line, or fewer than two verdict classes")
pin = out / "pin.lean"
pin.write_text(f"import {module}\n\nexample : BizKitVectors.checkAll {spec} "
               f'(vector_parts% "{os.path.relpath(path, out)}" {PART}).flatten = true := {theorem}\n', encoding="utf-8")
status, printed = lean(pin)
if status or printed.strip():
    raise SystemExit(f"{ob}: {theorem} does not state `checkAll {spec}` of every vector of {name} "
                     f"(exit {status}):\n{printed[-2000:]}")
print(f"{ob}: {theorem} states `checkAll {spec}` of every vector of {name}")


def flipped():
    """The first `step` line of a guarded vector, its verdict replaced by the header's first other class."""
    guarded = False
    for i, line in enumerate(lines):
        guarded = line.split()[2] == "guarded" if line.startswith("vector ") else guarded
        if guarded and line.startswith("step "):
            event, verdict = line.rstrip("\n").split(" => ")
            other = next(c for c in classes if c != verdict.split())
            return "".join(lines[:i] + [f"{event} => {' '.join(other)}\n"] + lines[i + 1:])
    raise SystemExit(f"{ob}: {name} has no fenced step")


def dropped():
    """The first `+` or `-` line deleted."""
    i = next((i for i, line in enumerate(lines) if line.startswith(("+ ", "- "))), None)
    if i is None:
        raise SystemExit(f"{ob}: {name} has no delta line")
    return "".join(lines[:i] + lines[i + 1:])


for control, corrupt in (("flipped", flipped), ("dropped", dropped), ("truncated", lambda: text[:text.rindex("end\n")])):
    (out / f"{control}.vec").write_text(corrupt(), encoding="utf-8")
    source = out / f"{control}.lean"
    source.write_text(f"import {module}\n\ntheorem refuted : BizKitVectors.checkAll {spec} "
                      f'(vector_lines% "{control}.vec") = false := by decide +kernel\n', encoding="utf-8")
    status, printed = lean(source)
    if status or printed.strip():
        raise SystemExit(f"{ob}: the kernel does not refute the {control} copy of {name} "
                         f"(exit {status}):\n{printed[-2000:]}")
    print(f"{ob}: the kernel refutes the {control} copy of {name}")
PY
  done
  if (( replay )); then
    lake build BizKitConformance
    lake env leanchecker --fresh --verbose BizKitConformance
  fi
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
