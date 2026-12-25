#!/usr/bin/env bash
# Model-checks formal/tla with TLC from a pinned tla2tools.jar. The main
# configuration must pass (invariants and liveness); each control must report
# a violation of the named invariant, and the witness must be reached, so a
# pass is not vacuous. A TLC error that is not a violation fails the check.
#
# Usage: formal/tla/check.sh   (needs java and python3)
set -euo pipefail
cd "$(dirname "$0")"
# One pin for every TLA+ check: formal/link/link.py (version and SHA-256).
jar=$(python3 -I ../link/link.py jar)
meta=$(mktemp -d)
trap 'rm -rf "$meta"' EXIT

tlc() {  # tlc SPEC CONFIG -> TLC's output; its exit status is judged by the caller
  java -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers 1 -metadir "$meta/$2" \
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
  # TLC 1.7.4 reports a generic temporal failure. Attribute it to the
  # requested property only when the configuration has that single property
  # and TLC actually emits a counterexample (not a parser or tool error).
  local properties
  properties=$(grep -E '^[[:space:]]*PROPERT(Y|IES)([[:space:]]|$)' "$2" || true)
  if [[ "$properties" != "PROPERTY $3" ]]; then
    echo "ERROR: $2 must select exactly PROPERTY $3" >&2; exit 1
  fi
  if grep -Fxq "Error: Temporal property $3 was violated." <<<"$out" ||
     { grep -Fxq "Error: Temporal properties were violated." <<<"$out" &&
       grep -Fxq "Error: The following behavior constitutes a counter-example:" <<<"$out" &&
       grep -qE '^State 1: ' <<<"$out"; }; then
    echo "ok: $2 violates $3"
  else
    echo "$out" >&2; echo "ERROR: $2 must violate $3" >&2; exit 1
  fi
}

expect_pass OperationsChat.tla OperationsChat.cfg
expect_violation OperationsChat.tla OperationsChatWitness.cfg NeverInline
expect_violation OperationsChat.tla OperationsChatBugLookup.cfg ChatAttached
expect_violation OperationsChat.tla OperationsChatBugEarlyReturn.cfg NoOrphanSlot
expect_temporal_violation OperationsChat.tla OperationsChatUnfair.cfg Returns
expect_pass LicenceOffline.tla LicenceOffline.cfg
expect_violation LicenceOffline.tla LicenceOfflineWitness.cfg NeverCutServed
expect_violation LicenceOffline.tla LicenceOfflineBugKillSwitch.cfg NeverStopped
expect_violation LicenceOffline.tla LicenceOfflineBugRogue.cfg OnlyVendorLists
expect_temporal_violation LicenceOffline.tla LicenceOfflineBugPhoneHome.cfg InstallsOffline
expect_pass WaitPostgres.tla WaitPostgres.cfg
expect_violation WaitPostgres.tla WaitPostgresStale.cfg WithdrawalMonotone
expect_violation WaitPostgres.tla WaitPostgresWithdrawWitness.cfg NeverFreshAfterWithdraw
expect_violation WaitPostgres.tla WaitPostgresRollbackWitness.cfg NeverRollbackPending
expect_temporal_violation WaitPostgres.tla WaitPostgresUnfair.cfg LockEventuallyReleased
expect_pass WaitConsentGrant.tla WaitConsentGrant.cfg
expect_violation WaitConsentGrant.tla WaitConsentGrantControl.cfg NoPostWithdrawalCommit
expect_violation WaitConsentGrant.tla WaitConsentGrantParallel.cfg NeverParallel
expect_violation WaitConsentGrant.tla WaitConsentGrantSibling.cfg NeverQueuedSiblingWithdrawn
expect_temporal_violation WaitConsentGrant.tla WaitConsentGrantUnfair.cfg EventuallyRelease
