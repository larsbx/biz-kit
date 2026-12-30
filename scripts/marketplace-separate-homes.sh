#!/usr/bin/env bash
# Phases C2 and C3 of ADR 2026-12-09 (owned software, membership and
# marketplace) across separately running installations:
#
#   C2 "Biz-kit's own extensions are listed, sold through one payment adapter
#      and installed by a second home from its entitlement."
#   C3 "A member sells a generated extension to another member, and a
#      standalone product to a buyer with no Biz-kit; both entitlements verify
#      offline; the buyer's host refuses a lock mismatch."
#
# Two seller homes run as their own OS processes (mix storefront.home): Biz-kit
# itself, selling its extension `school`, and the member Acme, selling its
# generated `clinic` as an extension and as a standalone product. Each serves
# a demo membership certificate. Then:
#
#   1. a member home (each command its own process, mix storefront.peer)
#      follows both by certificate, buys `school` (C2) and `clinic` (C3),
#      installs both, and checks both kept entitlements offline; its host
#      refuses the `clinic` entitlement against another lock;
#   2. a buyer with no Biz-kit uses only curl and Node: it buys `clinic` over
#      plain HTTP, downloads the entitlement, the seller's keys and the
#      membership certificate, then, after the seller has stopped, checks the
#      entitlement with buyer code (scripts/verify-entitlement.mjs),
#      which refuses another holder and another lock.
#
# Payments use the test adapter. Locally and in CI (the c2-c3-separate-homes
# job of the storefront_host workflow).
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root/apps/storefront_host"
. "$root/scripts/demo-purchase.sh"

export MIX_ENV=dev
mix compile >/dev/null

work=$(mktemp -d)
pids=()
cleanup() { for p in "${pids[@]}"; do kill "$p" 2>/dev/null || true; done; rm -rf "$work"; }
trap cleanup EXIT
fail() { echo "C2/C3 gate: $*" >&2; exit 1; }
peer() { mix storefront.peer "$@"; }
shows() { local out; out=$(peer "$1" "$2"); grep -q -- "$3" <<<"$out"; }
field() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$1" "$2"; }
lock_of() { awk -v a="$2" -v r="$3" '$1 == a && $2 == r { print $3 }' <<<"$1"; }

bizkit=https://biz-kit.example/actor
acme=https://acme.example/actor

start() { # name actor release [flag]
  mix storefront.home "$2" "$3" --info "$work/$1.json" ${4:-} >"$work/$1.log" 2>&1 &
  pids+=($!)
}
start bizkit "$bizkit" school
start acme "$acme" clinic --standalone
for name in bizkit acme; do
  for _ in $(seq 120); do [ -s "$work/$name.json" ] && break; sleep 0.5; done
  [ -s "$work/$name.json" ] || { cat "$work/$name.log" >&2; fail "$name did not start"; }
done
bizkit_url=$(field "$work/bizkit.json" url)
acme_url=$(field "$work/acme.json" url)

# 1. A member home buys Biz-kit's own extension (C2) and Acme's (C3).
peer init "$work/m" "Member Home"
peer follow "$work/m" "$bizkit" "$bizkit_url"
peer follow "$work/m" "$acme" "$acme_url"
peer sync "$work/m"
shows list "$work/m" "^$bizkit school " || fail "Biz-kit's listing is not shown"
shows list "$work/m" "^$acme clinic " || fail "Acme's listing is not shown"
peer buy "$work/m" "$bizkit" school
peer buy "$work/m" "$acme" clinic
installed=$(peer installed "$work/m")
school_lock=$(lock_of "$installed" "$bizkit" school)
clinic_lock=$(lock_of "$installed" "$acme" clinic)
[ -n "$school_lock" ] || fail "the member home did not install school (C2)"
[ -n "$clinic_lock" ] || fail "the member home did not install clinic (C3)"

kept() { ls -d "$work"/m/entitlements/*-"$1"; }
mix storefront.verify "$(kept school)/entitlement.json" "$(kept school)/keys.json" --holder "Member Home" --lock "$school_lock"
mix storefront.verify "$(kept clinic)/entitlement.json" "$(kept clinic)/keys.json" --holder "Member Home" --lock "$clinic_lock"
if mix storefront.verify "$(kept clinic)/entitlement.json" "$(kept clinic)/keys.json" --holder "Member Home" --lock "$school_lock" 2>/dev/null; then
  fail "the member's host accepted clinic's entitlement against school's lock"
fi

# 2. A buyer with no Biz-kit: curl and Node only.
b="$work/plain"
mkdir -p "$b"
order=$(curl -fsS -X POST --data-urlencode release=clinic --data-urlencode "holder=Plain Buyer" "$acme_url/checkout")
id=$(sed -n 's/.*data-order="\([^"]*\)".*/\1/p' <<<"$order" | head -1)
token=$(sed -n 's/.*data-token="\([^"]*\)".*/\1/p' <<<"$order" | head -1)
[ -n "$id" ] && [ -n "$token" ] || fail "checkout gave no order"
curl -fsS -X POST --data-urlencode "token=$token" "$acme_url/orders/$id/entitlement" -o "$b/entitlement.json"
curl -fsS "$acme_url/keys.json" -o "$b/keys.json"
curl -fsS "$acme_url/member.json" -o "$b/member.json"
digest=$(pin_demo_purchase "$b/member.json" "$b/keys.json" "$b/entitlement.json" \
  "$acme" "$(field "$work/acme.json" fingerprint)" "$id" clinic "$clinic_lock" "Plain Buyer" "$b/purchase.json")
shown_lock=$(curl -fsS "$acme_url/" | grep -o 'lock [0-9a-f]\{64\}' | head -1 | cut -d' ' -f2)
[ "$shown_lock" = "$clinic_lock" ] || fail "the page shows another lock than the member installed"

# The seller is gone; the check needs the saved purchase and receipt.
kill "${pids[1]}"; wait "${pids[1]}" 2>/dev/null || true
if curl -fsS "$acme_url/keys.json" >/dev/null 2>&1; then fail "the seller is still up"; fi

check() { node "$root/scripts/verify-entitlement.mjs" --purchase "$b/purchase.json" "$digest" "$b/entitlement.json" "$1" "$2"; }
[ "$(check "Plain Buyer" "$shown_lock")" = ok ] || fail "the plain buyer's entitlement does not verify"
[ "$(check "Other Buyer" "$shown_lock" || true)" = wrong_holder ] || fail "another holder was accepted"
[ "$(check "Plain Buyer" "$school_lock" || true)" = lock_mismatch ] || fail "another lock was accepted"

echo "C2/C3 gate passed"
