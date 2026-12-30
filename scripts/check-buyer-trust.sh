#!/usr/bin/env bash
# Local check for the buyer contract, also built and audited by the proof shards.
set -euo pipefail
cd "$(dirname "$0")/../formal/lean"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
export LEAN_PATH="$out"
lean --version
for module in BizKitPackageCoreStandalone BizKitBuyerTrust; do
  lean -DwarningAsError=true -o "$out/$module.olean" "$module.lean"
done
cat > "$out/Audit.lean" <<'LEAN'
import BizKitBuyerTrust
open BizKitBuyerTrust
#print axioms substituted_code
#print axioms provenance
#print axioms refused_stutters
#print axioms substituted_key
#print axioms cooperative_frame
#print axioms preserves_K
#print axioms replay_runs
#print axioms never_removed
#print axioms Controls.witness
#print axioms Controls.controls
LEAN
lean -DwarningAsError=true "$out/Audit.lean" | tee "$out/axioms"
if grep -Eq 'sorryAx|native_decide' "$out/axioms"; then exit 1; fi
