#!/usr/bin/env bash
# Gate N1 of docs/roadmap.md: "One release serves a home's storefront, feed,
# /member.json and peers, and a restart loses no order, entitlement, follow
# or install." Builds the `home` release and runs every home and every
# buyer command from it (bin/home eval StorefrontHost.CLI.main), each its own
# OS process:
#
#   1. a seller home serves from a directory (--dir); a buyer home follows it
#      by its membership certificate, syncs, and lists its release;
#   2. a browser-only buyer checks out over HTTP and gets its order's token;
#      the seller is killed with SIGKILL before the entitlement is fetched;
#   3. restarted on the same directory, the seller has the same key and
#      keys.json, delivers that order's entitlement, which the buyer's local
#      verifier checks with Node, and serves a feed the buyer accepts;
#   4. the buyer home buys and installs the release; the seller is killed
#      and restarted again, and the buyer's follow and install remain and
#      its next sync is accepted;
#   5. a seller whose store file is damaged refuses to start and leaves the
#      file as it was.
#
# No database, directory or other service. Locally and in CI (the
# network-home job of the storefront_host workflow).
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD

work=$(mktemp -d)
seller_pid= # the release script's process; the home's own BEAM is beam_pid
beam_pid=
cleanup() {
  for p in $beam_pid $seller_pid; do kill -9 "$p" 2>/dev/null || true; done
  rm -rf "$work"
}
trap cleanup EXIT
fail() { echo "N1 gate: $*" >&2; exit 1; }

. scripts/home-release-lib.sh
. scripts/demo-purchase.sh
build_home_release
port=$(free_port)

alpha=https://alpha.example/actor
seller_dir="$work/alpha"

start_seller() {
  rm -f "$work/alpha.json"
  cli home "$alpha" bakery --dir "$seller_dir" --port "$port" --info "$work/alpha.json" \
    >"$work/alpha.log" 2>&1 &
  seller_pid=$!
  for _ in $(seq 120); do [ -s "$work/alpha.json" ] && break; sleep 0.5; done
  [ -s "$work/alpha.json" ] || { cat "$work/alpha.log" >&2; fail "seller did not start"; }
  beam_pid=$(field "$work/alpha.json" pid)
}

# SIGKILL: no shutdown hook runs, so only what was on disk survives.
kill_seller() {
  kill -9 "$beam_pid"
  wait "$seller_pid" 2>/dev/null || true
  seller_pid= beam_pid=
  for _ in $(seq 40); do curl -sf "http://127.0.0.1:$port/" >/dev/null || break; sleep 0.25; done
  ! curl -sf "http://127.0.0.1:$port/" >/dev/null || fail "seller still answers after SIGKILL"
}

# 1. Seller, and a buyer home following it.
start_seller
url=$(field "$work/alpha.json" url)
fingerprint=$(field "$work/alpha.json" fingerprint)
curl -sf "$url/member.json" >"$work/member.json"
curl -sf "$url/keys.json" >"$work/keys-before.json"
cli peer init "$work/b" "Beta Home"
cli peer follow "$work/b" "$alpha" "$url"
cli peer sync "$work/b"
lock=$(cli peer list "$work/b" | awk -v a="$alpha" '$1 == a && $2 == "bakery" { print $3 }')
[ -n "$lock" ] || fail "buyer does not list the release"

# 2. A browser-only checkout, then SIGKILL before delivery.
curl -sf -X POST "$url/checkout" --data-urlencode release=bakery \
  --data-urlencode "holder=Ada Shop" >"$work/order.html"
order=$(grep -o 'data-order="[^"]*"' "$work/order.html" | cut -d'"' -f2)
token=$(grep -o 'data-token="[^"]*"' "$work/order.html" | cut -d'"' -f2)
[ -n "$order" ] && [ -n "$token" ] || fail "checkout gave no order"
kill_seller

# 3. Restart: same key, the order delivered and verified.
start_seller
[ "$(field "$work/alpha.json" fingerprint)" = "$fingerprint" ] || fail "key changed across restart"
curl -sf "$url/keys.json" | cmp -s - "$work/keys-before.json" || fail "keys.json changed across restart"
curl -sf -X POST "$url/orders/$order/entitlement" --data-urlencode "token=$token" \
  >"$work/entitlement.json" || fail "order lost across restart"
digest=$(pin_demo_purchase "$work/member.json" "$work/keys-before.json" "$work/entitlement.json" \
  "$alpha" "$fingerprint" "$order" bakery "$lock" "Ada Shop" "$work/purchase.json")
node scripts/verify-entitlement.mjs --purchase "$work/purchase.json" "$digest" \
  "$work/entitlement.json" "Ada Shop" "$lock"
cli peer sync "$work/b"

# 4. The buyer home buys; another SIGKILL and restart keep both sides.
cli peer buy "$work/b" "$alpha" bakery
kill_seller
start_seller
cli peer installed "$work/b" | grep -q "^$alpha bakery $lock$" || fail "install lost"
cli peer sync "$work/b"
cli peer list "$work/b" | grep -q "^$alpha bakery $lock " || fail "follow lost"
curl -sf -X POST "$url/orders/$order/entitlement" --data-urlencode "token=$token" |
  cmp -s - "$work/entitlement.json" || fail "the order's entitlement changed"
kill_seller

# 5. A damaged store stops the home and is left as it was.
printf 'not a store' >"$seller_dir/store.bin"
rm -f "$work/alpha.json"
if cli home "$alpha" bakery --dir "$seller_dir" --port "$port" --info "$work/alpha.json" \
  >"$work/damaged.log" 2>&1; then
  fail "a damaged store started"
fi
[ ! -e "$work/alpha.json" ] || fail "a damaged store served"
[ "$(cat "$seller_dir/store.bin")" = "not a store" ] || fail "a damaged store was overwritten"

echo "N1 gate passed"
