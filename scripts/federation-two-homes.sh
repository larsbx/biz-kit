#!/usr/bin/env bash
# Phase C4 of ADR 2026-12-09 (owned software, membership and marketplace):
# "Two independently run homes discover and buy each other's listings
# without a central service." Starts two homes as separate OS processes
# (mix storefront.home), each with its own store, signing key and port.
# Each home serves a demo membership certificate signed by the demo vendor
# key, which every buyer home trusts; a home's owner hands the other only
# its actor and URL. Then, each command a separate process
# (mix storefront.peer), each home:
#
#   1. follows the other by its certificate, pinning the key it vouches for;
#   2. syncs the other's signed feed and sees its one listing;
#   3. buys that listing and installs it from the entitlement;
#
# and afterwards:
#
#   4. a third home serving the alpha actor under another key, with no
#      certificate, is refused both by certificate and by alpha's
#      fingerprint, and a home whose membership has lapsed is not followed;
#   5. alpha stops; beta's sync of it fails, beta unfollows it, and beta's
#      install remains, as does its offline check of the kept entitlement.
#
# No directory, relay or other service is started or contacted. Locally and
# in CI (the c4-federation job of the storefront_host workflow).
set -euo pipefail
# Each command runs in the host app's directory, so only its own
# dependencies start: no database or other umbrella service.
cd "$(dirname "$0")/../apps/storefront_host"

export MIX_ENV=dev
mix compile >/dev/null

work=$(mktemp -d)
pids=()
cleanup() { for p in "${pids[@]}"; do kill "$p" 2>/dev/null || true; done; rm -rf "$work"; }
trap cleanup EXIT
fail() { echo "C4 gate: $*" >&2; exit 1; }
peer() { mix storefront.peer "$@"; }
shows() { local out; out=$(peer "$1" "$2"); grep -q -- "$3" <<<"$out"; }
field() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$1" "$2"; }

alpha=https://alpha.example/actor
beta=https://beta.example/actor

start() { # name actor release [flag]
  mix storefront.home "$2" "$3" --info "$work/$1.json" ${4:-} >"$work/$1.log" 2>&1 &
  pids+=($!)
}
start alpha "$alpha" bakery
start beta "$beta" garage
start mallory "$alpha" bakery --no-member
start lapsed https://lapsed.example/actor school --lapsed
for name in alpha beta mallory lapsed; do
  for _ in $(seq 120); do [ -s "$work/$name.json" ] && break; sleep 0.5; done
  [ -s "$work/$name.json" ] || { cat "$work/$name.log" >&2; fail "$name did not start"; }
done
[ "$(field "$work/alpha.json" url)" != "$(field "$work/beta.json" url)" ] || fail "homes share a port"

peer init "$work/a" "Alpha Home"
peer init "$work/b" "Beta Home"

# 1. Follow by URL alone: the membership certificate vouches for the key.
peer follow "$work/a" "$beta" "$(field "$work/beta.json" url)"
peer follow "$work/b" "$alpha" "$(field "$work/alpha.json" url)"

# 2. Discover.
peer sync "$work/a"
peer sync "$work/b"
shows list "$work/a" "^$beta garage " || fail "alpha does not see beta's listing"
shows list "$work/b" "^$alpha bakery " || fail "beta does not see alpha's listing"

# 3. Buy from each other and install.
peer buy "$work/a" "$beta" garage
peer buy "$work/b" "$alpha" bakery
shows installed "$work/a" "^$beta garage " || fail "alpha did not install garage"
shows installed "$work/b" "^$alpha bakery " || fail "beta did not install bakery"

# 4. Another key under alpha's name is refused, and changes nothing.
peer init "$work/c" "Gamma Home"
if peer follow "$work/c" "$alpha" "$(field "$work/mallory.json" url)" 2>/dev/null; then
  fail "followed a home with no membership certificate"
fi
if peer follow "$work/c" https://lapsed.example/actor "$(field "$work/lapsed.json" url)" 2>/dev/null; then
  fail "followed a home whose membership has lapsed"
fi
if peer follow "$work/c" "$alpha" "$(field "$work/mallory.json" url)" "$(field "$work/alpha.json" fingerprint)" 2>/dev/null; then
  fail "followed a home whose key does not match the fingerprint"
fi
[ -z "$(peer list "$work/c" | grep -v '^ok$')" ] || fail "a refused follow left listings"

# 5. Alpha goes away; beta keeps what it bought and can still check it offline.
kill "${pids[0]}"; wait "${pids[0]}" 2>/dev/null || true
if peer sync "$work/b" 2>/dev/null; then fail "synced a stopped home"; fi
peer unfollow "$work/b" "$alpha"
shows installed "$work/b" "^$alpha bakery " || fail "an install was lost"
kept=$(ls -d "$work"/b/entitlements/*-bakery)
installed=$(peer installed "$work/b")
lock=$(awk -v a="$alpha" '$1 == a && $2 == "bakery" { print $3 }' <<<"$installed")
mix storefront.verify "$kept/entitlement.json" "$kept/keys.json" --holder "Beta Home" --lock "$lock"

echo "C4 gate passed"
