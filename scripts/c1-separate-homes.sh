#!/usr/bin/env bash
# Phase C1 of ADR 2026-12-09 (owned software, membership and marketplace)
# across separately started processes: "A lapsed home passes the same local
# test suite as a member home; an advisor grant is issued, used and revoked."
#
# Two homes are installed from files (the demo install directory: licence,
# trusted vendor key, a bought entitlement and the seller's keys), one with a
# lapsed membership and one whose cooperative certificate (member.json) is paid
# through 2099. Each command below is its own
# OS process (mix storefront.local), reading and writing only its home's
# directory:
#
#   1. the C1 local suite (StorefrontHost.C1) runs on each home; their
#      digests, results and home membership aside, must be equal, and a home
#      with other local data must give another digest;
#   2. on the member home an advisor grant is issued, used on site and over
#      the relay, and revoked, each step a separate process restoring and
#      saving the home; the ledger export shows each step;
#   3. on the lapsed home the advisor grant is issued, used on site and
#      revoked; only the relay read, the one network command, is refused.
#
# Locally and in CI (the c1-separate-homes job of the storefront_host
# workflow). The relay read is the call a relay would make, not a relay.
set -euo pipefail
cd "$(dirname "$0")/../apps/storefront_host"

export MIX_ENV=dev
mix compile >/dev/null

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "C1 gate: $*" >&2; exit 1; }
local_() { mix storefront.local "$@"; }
refused() { if local_ "$@" >"$work/out" 2>&1; then return 1; fi; grep -q "refused: :$REASON" "$work/out"; }
digest() { local_ suite "$1" | sed -n 's/^digest //p'; }
set_json() { python3 -c 'import json,sys; p,k,v=sys.argv[1:]; d=json.load(open(p)); d[k]=v; json.dump(d,open(p,"w"))' "$@"; }

local_ demo-files "$work/lapsed"
cp -r "$work/lapsed" "$work/member"
local_ demo-member "$work/member" 2099-01-01
cp -r "$work/lapsed" "$work/other"
set_json "$work/other/install.json" lock "$(printf '0%.0s' $(seq 64))"

# 1. The same local suite, compared by digest across processes.
lapsed=$(digest "$work/lapsed")
member=$(digest "$work/member")
other=$(digest "$work/other")
[ -n "$member" ] || fail "no digest"
[ "$lapsed" = "$member" ] || fail "a lapsed home's local suite differs from a member's"
[ "$other" != "$member" ] || fail "the digest does not tell apart homes with other local data"

# 2. A member home: an advisor grant issued, used and revoked, one process each.
m="$work/member"
local_ install "$m"
REASON=no_grant refused relay "$m" "Bea Books" ledger 2026-12-17 || fail "relay read before a grant"
local_ grant "$m" "Bea Books" ledger 2026-12-31 2026-12-17
local_ relay "$m" "Bea Books" ledger 2026-12-18
local_ read "$m" "Bea Books" ledger 2026-12-18
REASON=scope refused read "$m" "Bea Books" payroll 2026-12-18 || fail "a read outside the grant's scope"
local_ revoke "$m" "Bea Books" 2026-12-19
REASON=no_grant refused relay "$m" "Bea Books" ledger 2026-12-19 || fail "relay read after revoke"
REASON=no_grant refused read "$m" "Bea Books" ledger 2026-12-19 || fail "on-site read after revoke"
entries=$(local_ export "$m" 2026-12-20)
for kind in "kind: :grant" "kind: :revoke"; do
  grep -q "$kind" <<<"$entries" || fail "the ledger lost a step ($kind)"
done
[ "$(grep -o 'ok: true' <<<"$entries" | wc -l)" -eq 4 ] || fail "the ledger does not show four successful steps"

# 3. A lapsed home: everything on site works; the relay is refused.
l="$work/lapsed"
local_ install "$l"
local_ grant "$l" "Bea Books" ledger 2026-12-31 2026-12-17
local_ read "$l" "Bea Books" ledger 2026-12-18
REASON=not_member refused relay "$l" "Bea Books" ledger 2026-12-18 || fail "a lapsed home served the relay"
local_ revoke "$l" "Bea Books" 2026-12-19

echo "C1 gate passed"
