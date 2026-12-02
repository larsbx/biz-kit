#!/usr/bin/env bash
# Runs every Quint check formal/registry.json plans, one row per witness as
# `scripts/formal_registry_audit.py --plan quint` prints it:
#   file main control invariant witness max_steps witness_max_steps run_samples run_steps
# Once per (file, main, invariant, bounds): typecheck, sampled safety and
# bounded Apalache verification. Once per (file, control, invariant): the
# negative control must violate the invariant. Per witness: simulation must
# reach it, and Apalache must too within witness_max_steps (it reports a
# violation and exits non-zero), so the invariant does not hold vacuously.
# Lean obligations are checked by formal/lean/check.sh, which the static audit
# requires them to be in.
#
# Usage: check_coverage.sh [PLAN | --self-test]. PLAN is a file of plan rows
# (default: the registry's plan); an empty plan fails. --self-test runs this
# script on rows over the fixture formal/quint/fixtures/deep_witness.qnt: one
# passes, and each other row breaks one check and must fail with its error.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$here/.."
# Extra `quint run` options, e.g. QUINT_RUN_OPTS=--backend=typescript offline.
read -r -a run_opts <<<"${QUINT_RUN_OPTS:-}"

if [[ ${1:-} == --self-test ]]; then
  expect() {  # expect ROW ERROR: checking ROW fails with ERROR in its output, or passes if ERROR is empty
    local out status=0
    out=$(bash "$here/check_coverage.sh" <(echo "$1") 2>&1) || status=$?
    if { [[ -z $2 ]] && ((status == 0)); } || { [[ -n $2 ]] && ((status != 0)) && grep -qF -- "$2" <<<"$out"; }; then
      echo "self-test: ${2:-passes}: $1"
      return
    fi
    echo "$out" >&2
    echo "ERROR: self-test: expected ${2:-a pass} (exit $status): $1" >&2
    exit 1
  }
  fixture="formal/quint/fixtures/deep_witness.qnt deep_witness_guarded"
  expect "$fixture deep_witness_unguarded obligation deepWitness 6 8 3000 25" ""
  expect "$fixture deep_witness_unguarded obligation deepWitness 6 6 3000 25" \
    "ERROR: Apalache does not reach witness deepWitness within 6 steps"
  expect "$fixture deep_witness_unguarded obligation earlyWitness 6 6 3000 25" \
    "ERROR: Apalache does not reach witness earlyWitness within 6 steps"
  expect "$fixture deep_witness_unguarded obligation rangeWitness 6 8 3000 25" \
    "ERROR: Apalache does not reach witness rangeWitness within 8 steps"
  expect "$fixture deep_witness_unguarded obligation obligation 6 8 3000 25" \
    "ERROR: witness obligation is unreachable"
  expect "$fixture deep_witness_guarded obligation deepWitness 6 8 3000 25" \
    "ERROR: control deep_witness_guarded does not violate obligation"
  expect "$fixture deep_witness_unguarded deepWitness deepWitness 6 8 3000 25" "[violation]"
  expect "$fixture deep_witness_unguarded deepWitness deepWitness 8 8 1 5" "[violation]"
  expect "" "ERROR: the plan has no Quint check"
  exit 0
fi

violated() {  # simulation reaches a violation
  local out
  out=$(quint run "${run_opts[@]}" "$@" --max-samples=10000 --max-steps=25 --seed=1 2>&1 || true)
  grep -q '\[violation\]' <<<"$out"
}
found() {  # Apalache reaches a violation: it reports one and exits non-zero
  local out status=0
  out=$(quint verify "$@" 2>&1) || status=$?
  [[ $status -ne 0 ]] && grep -q '\[violation\]' <<<"$out"
}
plan() {
  if [[ $# -gt 0 ]]; then cat -- "$1"; else python3 -I scripts/formal_registry_audit.py --plan quint; fi
}

rows=$(plan "$@")
if [[ -z $rows ]]; then
  echo "ERROR: the plan has no Quint check" >&2
  exit 1
fi
declare -A checked
while read -r model main control invariant witness steps witness_steps samples run_steps; do
  if [[ -z ${checked["$model $main $invariant $steps $samples $run_steps"]:-} ]]; then
    checked["$model $main $invariant $steps $samples $run_steps"]=1
    echo "== $model $main: $invariant (depth $steps, $samples runs of $run_steps steps)"
    quint typecheck "$model"
    quint run "${run_opts[@]}" --main="$main" "$model" --invariant="$invariant" \
      --max-samples="$samples" --max-steps="$run_steps" --seed=1
    quint verify --main="$main" "$model" --invariant="$invariant" --max-steps="$steps"
  fi
  if [[ $control != - && -z ${checked["$model $control $invariant"]:-} ]]; then
    checked["$model $control $invariant"]=1
    echo "== $model $control: must violate $invariant"
    if ! violated --main="$control" "$model" --invariant="$invariant"; then
      echo "ERROR: control $control does not violate $invariant; the guard is not what makes it hold" >&2
      exit 1
    fi
  fi
  echo "== $model $main: witness $witness (Apalache depth $witness_steps)"
  if ! violated --main="$main" "$model" --invariant="$witness"; then
    echo "ERROR: witness $witness is unreachable; $invariant may hold vacuously" >&2
    exit 1
  fi
  if ! found --main="$main" "$model" --invariant="$witness" --max-steps="$witness_steps"; then
    echo "ERROR: Apalache does not reach witness $witness within $witness_steps steps;" \
      "raise witness_max_steps, never drop the witness" >&2
    exit 1
  fi
done <<<"$rows"
