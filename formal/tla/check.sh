#!/usr/bin/env bash
# Model-checks formal/tla with TLC from a pinned tla2tools.jar. The main
# configuration must pass (invariants and liveness); each control must report
# a violation of the named invariant, and the witness must be reached, so a
# pass is not vacuous. A TLC error that is not a violation fails the check.
#
# Usage: formal/tla/check.sh   (needs java; caches the jar in $TLA_HOME)
set -euo pipefail
cd "$(dirname "$0")"
version=v1.8.0
sha=71c10e61d3ffe3b55549a9915142f5e2da106449d83119ee5418524ac719aae7
home=${TLA_HOME:-$HOME/.cache/tla}
jar="$home/tla2tools-$version.jar"
if ! echo "$sha  $jar" | sha256sum -c --status 2>/dev/null; then
  mkdir -p "$home"
  curl -fsSL --retry 3 --retry-all-errors -o "$jar.part" \
    "https://github.com/tlaplus/tlaplus/releases/download/$version/tla2tools.jar"
  echo "$sha  $jar.part" | sha256sum -c --status || { echo "tla2tools.jar checksum mismatch" >&2; exit 1; }
  mv "$jar.part" "$jar"
fi
meta=$(mktemp -d)
trap 'rm -rf "$meta"' EXIT

tlc() {  # tlc SPEC CONFIG -> TLC's output; its exit status is judged by the caller
  java -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers auto -noGenerateSpecTE -metadir "$meta/$2" \
    -config "$2" "$1" 2>&1 || true
}

expect_pass() {
  local out; out=$(tlc "$1" "$2")
  if grep -q "Model checking completed. No error has been found." <<<"$out"; then
    echo "ok: $2 passes ($(grep -oE '[0-9]+ distinct states found' <<<"$out" | head -1))"
  else
    echo "$out" >&2; echo "ERROR: $2 must pass" >&2; exit 1
  fi
}

expect_violation() {  # expect_violation SPEC CONFIG INVARIANT
  local out; out=$(tlc "$1" "$2")
  if grep -q "Error: Invariant $3 is violated." <<<"$out"; then
    echo "ok: $2 violates $3"
  else
    echo "$out" >&2; echo "ERROR: $2 must violate $3" >&2; exit 1
  fi
}

expect_temporal_violation() {  # expect_temporal_violation SPEC CONFIG PROPERTY
  local out; out=$(tlc "$1" "$2")
  if grep -q "Error: Temporal property $3 was violated." <<<"$out"; then
    echo "ok: $2 violates $3"
  else
    echo "$out" >&2; echo "ERROR: $2 must violate $3" >&2; exit 1
  fi
}

expect_pass OperationsChat.tla OperationsChat.cfg
# The browser replay's paths (all edges of this model's state graph) are current.
python3 -I paths.py "$jar" ../../apps/task_host/test/fixtures/formal/operations_chat.paths.json --check
expect_violation OperationsChat.tla OperationsChatWitness.cfg NeverInline
expect_violation OperationsChat.tla OperationsChatBugLookup.cfg ChatAttached
expect_violation OperationsChat.tla OperationsChatBugEarlyReturn.cfg NoOrphanSlot
expect_temporal_violation OperationsChat.tla OperationsChatUnfair.cfg Returns
