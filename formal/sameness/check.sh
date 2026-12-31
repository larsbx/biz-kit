#!/usr/bin/env bash
# Lean ≡ Quint sameness links (formal_layer §1.7–1.8) for registered obligations.
#
# Usage: check.sh [--only local|S1|S2|S3] <obligation id>...
#
# Per obligation, from its formal/registry.json sameness block (`--plan sameness`), once
# `formal_vectors list` shows the registered model as the obligation's codec, of its Quint
# file and spec (A7):
#   local  method local: shape.py must classify the spec (else `FAIL local-shape`: the
#          method does not apply, and no family runs), then the Lean-chosen `local` edge
#          and obligation families run within one max_family_runs budget, and Apalache
#          checks the initial states (E1) (exhaustive at Quint's instance,
#          classifier-trusted); method reachable: shape.py's reachable reading must accept
#          the spec (else `FAIL local-shape`), then every action instance at every state
#          Lean reaches, in both modes and at most max_states per mode (a tool error above
#          that), runs with every registered predicate expected before its step and, where
#          Lean steps, after it (`.fail()` where Lean refuses), within the same budget,
#          and E1 (exhaustive at Quint's instance: both sides deterministic per instance,
#          with the same alphabet and initial states); method depth: a tool error, as
#          formal_vectors has no depth-bounded family (the audit refuses the method);
#          method sampled: nothing.
#   S1     Lean → Quint: every distinct edge the projections of the obligation's committed
#          vectors traverse, each in the mode its step was judged in, once every committed
#          step commutes with the projection (each step P takes that projects to an action
#          is the twin's step between the projected states, every other step leaves the
#          projected state as it was; else formal_vectors prints `FAIL projection: …` and
#          no shard runs); without vector conformance, the edges of seeded Lean walks of
#          the twin, both modes (sampled).
#   S2     Quint → Lean: seeded `quint run --mbt` walks of the probe modules (probe_module.py),
#          guarded and control, as itf.py histories that Lean replays in one call, each trace
#          in its own mode: every registered predicate must be seen true and false, and the
#          fence keeps the obligation true on guarded walks (sampled). A state's probe is
#          recorded on its successor, so a walk takes one step past itf.steps: a walk that
#          does not deadlock has every state to that depth probed; its last state never is.
#   S3     Apalache's shortest trace to each witness and to the control's violation,
#          certified reachable in Lean by `decide`, the registered witness or control
#          theorem pinned to the proposition certified; a certificate that uses `sorry` is a
#          tool error.
#
# formal_vectors (formal/lean, `lake build formal_vectors`; FORMAL_VECTORS overrides the
# binary) runs in formal/lean, every path it is given or prints absolute; <dir> holds a copy
# of the obligation's Quint file, imported by its stem:
#   list prints `<ob> <model> <Quint file stem> <spec>` per obligation it has a codec for;
#   quint-local <ob> <dir>, quint-sma <ob> <dir>, quint-reach <ob> <dir> <max_states> and
#   quint-edges <ob> <dir> [<vectors>] write Quint shards into <dir> and print one line per shard,
#   `<file> <module> <runs>`, every run named r<digits>, and may print lines
#   `verify <file> <module> <invariant> ok|violation`: Apalache's verdict expected of the
#   invariant on the module's initial states (E1, quint-local's and quint-reach's).
#   quint-local, quint-sma and quint-reach read shape.py's reading of the row's method in
#   <dir>/shape.json: quint-local's family is 𝔽 of the Lean shape, quint-sma's every state of
#   at most two elements across the components, which covers both sides' clauses, and
#   quint-reach's every action instance at every state Lean reaches, a tool error above
#   <max_states> states in a mode. They refuse only a spec whose components and ghosts are not
#   the codec's, or whose action instances are not Lean's, which voids `determined` (for
#   quint-reach, the induction from the initial states), and quint-reach a codec that lists a
#   ghost, since the reachable family compares every var (D2); a form that differs from
#   Lean's is the runs' to expose, as `determined` holds for any Quint shape in the grammar;
#   itf-replay <ob> reads histories of both modes on stdin;
#   certify <ob> <witness>|control <dir> <theorem> reads one history on stdin and prints
#   the path of the Lean module of `decide` certificates it writes, which pins <theorem>,
#   the registered Lean theorem, to the proposition certified.
# A refusal, a committed step that does not commute with the projection, a replay or a
# certificate that disagrees prints `FAIL <reason>` lines and exits 1, which refutes the link;
# FAIL lines with any other exit status are a tool error.
#
# Every shard runs once, with `quint test --backend=typescript --match='^r[0-9]+$'`, in
# parallel, and must report exactly its runs passing: `quint test` that matches nothing
# exits 0. A shard listed twice is a tool error. Then each `verify` line runs `quint verify
# --max-steps=0`, one at a time (Apalache serves one), and must give the verdict expected.
# Exit 0: every link passed; 1: a link refuted sameness (a `FAIL <link>` line says
# which); 2: a usage or tool error, which establishes nothing. QUINT names the quint
# executable (default quint); put the pinned Lean first on PATH.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
export QUINT=${QUINT:-quint}
links=(local S1 S2 S3)

usage() { echo "usage: $0 [--only local|S1|S2|S3] <obligation id>..." >&2; exit 2; }
tool_error() { echo "TOOL ERROR: $*" >&2; exit 2; }
refuted=0
fail() { echo "FAIL $1: $2"; refuted=1; }

only=""
if [[ ${1:-} == --only ]]; then
  [[ $# -ge 2 && " ${links[*]} " == *" $2 "* ]] || usage
  only=$2
  shift 2
fi
(( $# )) || usage

scratch=$(cd "$(mktemp -d "${RUNNER_TEMP:-/tmp}/bizkit-sameness.XXXXXX")" && pwd) || tool_error "no scratch directory"
trap 'rm -rf "$scratch"' EXIT
plan=$(python3 -I "$root/scripts/formal_registry_audit.py" --root "$root" --plan sameness) ||
  tool_error "formal/registry.json gives no sameness plan"
if [[ -n ${FORMAL_VECTORS:-} ]]; then
  exe=$FORMAL_VECTORS
else
  (cd "$root/formal/lean" && lake build formal_vectors) >&2 || tool_error "lake build formal_vectors"
  exe=$root/formal/lean/.lake/build/bin/formal_vectors
fi
listed=$(cd "$root/formal/lean" && "$exe" list) || tool_error "formal_vectors list"

# shard <file> <module> <runs>: writes <file>.status (pass, fail or error) and <file>.why.
shard() {
  local file=$1 module=$2 runs=$3 status passing failed
  (cd "$(dirname "$file")" &&
    "$QUINT" test --backend=typescript --main="$module" --match='^r[0-9]+$' "$(basename "$file")") >"$file.log" 2>&1
  status=$?
  passing=$(sed -nE 's/^ *([0-9]+) passing.*/\1/p' "$file.log" | tail -1)
  failed=$(sed -nE 's/^ *([0-9]+) failed$/\1/p' "$file.log" | tail -1)
  if [[ -n $failed && $status -ne 0 ]]; then
    echo fail >"$file.status"; echo "$failed of $runs runs failed" >"$file.why"
  elif [[ $status -eq 0 && ${passing:-0} == "$runs" ]]; then
    echo pass >"$file.status"
  else
    echo error >"$file.status"; echo "${passing:-0} of $runs runs passing (exit $status)" >"$file.why"
  fi
}
export -f shard

# vectors <link> <out> <subcommand…>: formal_vectors in formal/lean, its stdout kept in <out>;
# exit 1 with FAIL lines refutes (and returns 1), exit 0 without them passes, anything else
# is a tool error.
vectors() {
  local link=$1 out=$2 status failed=0
  shift 2
  (cd "$root/formal/lean" && "$exe" "$@") >"$out"
  status=$?
  grep -q '^FAIL ' "$out" && failed=1
  if (( status == 1 && failed )); then
    fail "$link" "$(grep '^FAIL ' "$out" | head -3 | sed 's/^FAIL //' | paste -sd ';' -)"
    return 1
  fi
  (( status == 0 && !failed )) || tool_error "$link: formal_vectors $* (exit $status): $(tail -5 "$out")"
}

# emit <link> <formal_vectors subcommand…>: its shard manifest, every line checked, joins
# `manifests`, and its `verify` lines join `verifies`; a refusal refutes <link> and returns 1.
emit() {
  local link=$1 out="$dir/$1.$2.out" manifest="$dir/$1.$2.runs" file module runs
  shift
  vectors "$link" "$out" "$@" || return 1
  grep -v '^verify ' "$out" >"$manifest"
  grep '^verify ' "$out" >"$manifest.verify"
  [[ -s $manifest ]] || tool_error "$link: formal_vectors $* wrote no shard"
  while read -r file module runs; do
    [[ $file == /* && -f $file && $module =~ ^[A-Za-z_][A-Za-z0-9_]*$ && $runs =~ ^[1-9][0-9]*$ ]] ||
      tool_error "$link: formal_vectors $1 printed the shard line '$file $module $runs'"
  done <"$manifest"
  while read -r line; do
    [[ $line =~ ^verify\ /[^\ ]+\.qnt\ [A-Za-z_][A-Za-z0-9_]*\ [A-Za-z_][A-Za-z0-9_]*\ (ok|violation)$ &&
      -f $(cut -d' ' -f2 <<<"$line") ]] || tool_error "$link: formal_vectors $1 printed the line '$line'"
  done <"$manifest.verify"
  manifests+=("$manifest")
  verifies+=("$manifest.verify")
}

# inits <link>: each `verify` line of the emitted manifests, one at a time.
inits() {
  local link=$1 file module invariant expected log outcome
  while read -r _ file module invariant expected; do
    log=$file.$invariant.log
    (cd "$(dirname "$file")" && "$QUINT" verify --main="$module" --max-steps=0 --invariant="$invariant" \
      "$(basename "$file")") >"$log" 2>&1
    case $?:$(grep -o -m1 '\[ok\]\|\[violation\]' "$log") in
      0:\[ok\]) outcome=ok ;;
      [1-9]*:\[violation\]) outcome=violation ;;
      *) tool_error "$link: quint verify $module $invariant: $(tail -5 "$log")" ;;
    esac
    [[ $outcome == "$expected" ]] && continue
    if [[ $expected == ok ]]; then
      fail "$link" "init: an initial state of $module violates $invariant"
    else
      fail "$link" "init: no initial state of $module violates $invariant"
    fi
  done < <(cat /dev/null "${verifies[@]}")
  verifies=()
}

# runs <link> <budget>: every shard of the emitted manifests, once each, within one budget,
# then their init checks.
runs() {
  local link=$1 budget=$2 all="$dir/$1.runs" file module runs total=0 twice
  cat "${manifests[@]}" >"$all"
  manifests=()
  twice=$(awk 'seen[$1]++ { print $1; exit }' "$all")
  [[ -z $twice ]] || tool_error "$link: shard $twice is listed twice"
  while read -r file module runs; do total=$((total + runs)); done <"$all"
  (( total <= budget )) || tool_error "$link: $total runs exceed the budget of $budget"
  xargs -P "$(nproc)" -L 1 bash -c 'shard "$@"' _ <"$all"
  while read -r file module runs; do
    case $(cat "$file.status" 2>/dev/null) in
      pass) ;;
      fail) fail "$link" "$(basename "$file"): $(cat "$file.why")" ;;
      *) tool_error "$link: $(basename "$file"): $(cat "$file.why" 2>/dev/null) $(tail -5 "$file.log" 2>/dev/null)" ;;
    esac
  done <"$all"
  echo "$link: $total runs in $(wc -l <"$all") shards" >&2
  inits "$link"
}

family() {
  local classified
  case ${row[method]} in
    local | reachable)
      python3 -I "$here/shape.py" "$dir/$base" "${row[spec]}" --guard "${row[guard]}" \
        --invariant "${row[invariant]}" --method "${row[method]}" >"$dir/shape.json" 2>"$dir/shape.err"
      classified=$?
      if (( classified == 1 )); then
        fail local-shape "shape.py rejects ${row[spec]}: $(head -3 "$dir/shape.err" | paste -sd ';' -)"
        return
      fi
      (( classified == 0 )) || tool_error "local: shape.py: $(cat "$dir/shape.err")"
      if [[ ${row[method]} == local ]]; then
        emit local quint-local "$ob" "$dir" && emit local quint-sma "$ob" "$dir" || return
      else
        emit local quint-reach "$ob" "$dir" "${row[max_states]}" || return
      fi ;;
    depth)
      tool_error "local: sameness method depth is not implemented yet: formal_vectors has no depth-bounded family" ;;
    sampled) echo "local: $ob is sampled; no exhaustive family" >&2; return ;;
  esac
  runs local "${row[family_runs]}"
}

walks() {
  local mode traces files itf=() walked=() probed deepest
  for mode in guarded control; do
    [[ $mode == guarded ]] && traces=${row[traces]} || traces=${row[control_traces]}
    [[ $mode == control && ${row[control]} == - ]] && continue
    python3 -I "$here/probe_module.py" "./${base%.qnt}" "${row[spec]}" "${row[guard]}" "$mode" \
      ${row[predicates]//,/ } >"$dir/probe_$mode.qnt" || tool_error "S2: probe_module.py"
    mkdir -p "$dir/s2_$mode"
    (cd "$dir" && "$QUINT" run --backend=rust --mbt --main="probe_$mode" --init=probeInit --step=probeStep \
      --seed="${row[seed]}" --max-samples="$traces" --n-traces="$traces" --max-steps="$((row[steps] + 1))" \
      --out-itf="s2_$mode/t_{seq}.itf.json" "probe_$mode.qnt") >"$dir/s2_$mode.log" 2>&1 ||
      tool_error "S2: quint run ($mode): $(tail -5 "$dir/s2_$mode.log")"
    files=("$dir/s2_$mode"/*.itf.json)
    [[ -f ${files[0]} && ${#files[@]} -eq $traces ]] || tool_error "S2: quint run wrote ${#files[@]} of $traces traces"
    itf+=("--$mode" "${files[@]}")
    walked+=("$traces $mode")
  done
  python3 -I "$here/itf.py" "${itf[@]}" >"$dir/s2.hist" || tool_error "S2: itf.py"
  vectors S2 "$dir/s2.replay" itf-replay "$ob" <"$dir/s2.hist" || return
  read -r probed deepest < <(awk '$1 == "trace" {n = 0} $1 == "probe" {n++; all++} $1 == "end" && n > most {most = n}
    END {print all + 0, most - 1}' "$dir/s2.hist")
  echo "S2: replayed ${walked[0]}${walked[1]:+ and ${walked[1]}} walks of up to $((row[steps] + 1)) steps," \
    "$probed states probed, the deepest at step $deepest" >&2
}

edges() {
  local vectors=()
  if [[ ${row[vectors]} != - ]]; then
    [[ -f $root/${row[vectors]} ]] || tool_error "S1: no vector file ${row[vectors]}"
    vectors=("$root/${row[vectors]}")
  fi
  emit S1 quint-edges "$ob" "$dir" "${vectors[@]}" && runs S1 "${row[edges]}"
}

certificates() {
  local targets=() target name module invariant mode theorem cert out
  [[ ,${row[certificates]}, == *,witnesses,* ]] &&
    for name in ${row[witnesses]//,/ }; do
      theorem=$(tr , '\n' <<<"${row[lean_witnesses]}" | sed -n "s/^$name://p")
      [[ -n $theorem ]] || tool_error "S3: $ob registers no Lean theorem for its witness $name"
      targets+=("$name ${row[main]} $name guarded $theorem")
    done
  [[ ,${row[certificates]}, == *,control,* ]] &&
    targets+=("control ${row[control]} ${row[invariant]} control ${row[lean_control]}")
  for target in "${targets[@]}"; do
    read -r name module invariant mode theorem <<<"$target"
    [[ $module != - && $theorem != - ]] ||
      tool_error "S3: $ob certifies its control but names no control module or Lean control theorem"
    (cd "$dir" && "$QUINT" verify --main="$module" --invariant="$invariant" --max-steps="${row[witness_max_steps]}" \
      --out-itf="s3_$name.itf.json" "$base") >"$dir/s3_$name.log" 2>&1
    if ! grep -q '\[violation\]' "$dir/s3_$name.log"; then
      grep -q '\[ok\]' "$dir/s3_$name.log" || tool_error "S3: quint verify $module $invariant: $(tail -5 "$dir/s3_$name.log")"
      fail S3 "Apalache finds no trace of $module violating $invariant within ${row[witness_max_steps]} steps"
      continue
    fi
    python3 -I "$here/itf.py" "--$mode" "$dir/s3_$name.itf.json" >"$dir/s3_$name.hist" || tool_error "S3: itf.py ($name)"
    vectors S3 "$dir/s3_$name.out" certify "$ob" "$name" "$dir" "$theorem" <"$dir/s3_$name.hist" || continue
    cert=$(tail -1 "$dir/s3_$name.out")
    [[ -f $cert ]] || tool_error "S3: certify $name printed no module path"
    if out=$(cd "$root/formal/lean" && lake env lean "$cert" 2>&1); then
      grep -q 'declaration uses .sorry.' <<<"$out" || continue  # Lean 4.35 quotes it in backticks
      tool_error "S3: the $name certificate $cert proves nothing: $(grep -m1 sorry <<<"$out")"
    fi
    if grep -q 'proved that the proposition' <<<"$out" && grep -q 'is false' <<<"$out"; then
      fail S3 "the $name certificate is refuted: $(grep -m1 error <<<"$out")"
    elif grep -qi 'error: .*type mismatch' <<<"$out" && grep -qxF -e "  $theorem" -e "  @$theorem" <<<"$out"; then
      fail S3 "$theorem does not state the proposition the $name certificate proves"
    else
      tool_error "S3: lake env lean $cert: $(tail -5 <<<"$out")"
    fi
  done
}

for ob in "$@"; do
  line=$(awk -v ob="ob=$ob" '$1 == ob' <<<"$plan")
  [[ -n $line ]] || tool_error "$ob has no sameness block in formal/registry.json"
  unset row
  declare -A row=()
  for field in $line; do row[${field%%=*}]=${field#*=}; done
  codec="$ob ${row[model]} $(basename "${row[file]}" .qnt) ${row[spec]}"
  grep -qxF "$codec" <<<"$listed" || tool_error "formal_vectors list has no line '$codec'"
  dir=$scratch/$ob base=$(basename "${row[file]}")
  mkdir -p "$dir" && cp "$root/${row[file]}" "$dir/" || tool_error "$ob: cannot copy ${row[file]}"
  for link in "${links[@]}"; do
    [[ -z $only || $only == "$link" ]] || continue
    manifests=() verifies=()
    case $link in
      local) family ;;
      S1) edges ;;
      S2) walks ;;
      S3) certificates ;;
    esac
  done
done
(( refuted )) && exit 1
echo "sameness: ${only:-every link} agrees for $*"
