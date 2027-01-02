#!/usr/bin/env bash
# Gate N2 of docs/roadmap.md: "Three or more homes, each in its own network
# namespace with its own address on a virtual network, pass C1-C4 with no
# loopback path, and recover from a peer restart and a partition."
#
# Builds the `home` release and starts three homes, alpha, beta and gamma,
# each in its own network namespace with one virtual ethernet link to a
# shared bridge (in a fifth namespace) and its own address, 10.77.0.1-3; a
# fourth namespace, plain, at 10.77.0.4, is a buyer with no Biz-kit. Each
# namespace resolves the homes by name (alpha.bk.test, ...) from its own
# hosts file. Nothing has a route to the others but over the bridge, a home
# serves only on its own address, and every command, seller or buyer, runs
# from the release inside its home's namespace. Alpha sells its release as
# an extension and as a standalone product. Then:
#
#   1. (C2, C4) each home follows the other two by membership certificate,
#      syncs, and buys and installs both of their releases: six purchases;
#      (C3) each checks both kept entitlements offline and refuses one
#      against the other's lock;
#   2. (C3) the plain buyer, with curl, Node and an independently provisioned
#      verifier (docs/n3-buyer-trust.md), buys alpha's release, downloads the
#      entitlement, alpha's keys and certificate and the standalone package,
#      pins the purchase against the demo vendor key and alpha's fingerprint,
#      and with its own link down checks the entitlement and installs the
#      package from its purchase record and the bundle alone;
#   3. beta is killed with SIGKILL and restarted on its directory; it keeps
#      its key, and alpha and gamma sync it again and accept its feed;
#   4. gamma's link is taken down: alpha's sync reaches beta and not gamma,
#      and alpha keeps gamma's listing and install; gamma reaches nobody;
#      (C1) cut off, gamma runs the C1 local suite on a lapsed and a member
#      install and gets one digest, and issues, uses and revokes an advisor
#      grant on each, the lapsed one refusing only the relay read;
#   5. the link comes back up and every home syncs every peer again;
#   6. (N4) the vendor revokes beta from today: every home serves the signed
#      list, alpha and gamma learn it when they sync, show none of beta's
#      listings and refuse its feed and a new purchase, and keep what they
#      bought from it;
#   7. (N4) gamma rotates twice while stopped, and is restarted
#      on its directory with a certificate for the new key: alpha follows
#      the new key when it syncs (K1), buys from gamma under it, keeps its
#      first purchase, which still verifies against the old key gamma
#      still serves beside the new one.
#
# Needs iproute2 and root (it uses sudo when not root). Locally and in CI
# (the virtual-network job of the storefront_host workflow).
set -euo pipefail
cd "$(dirname "$0")/.."

if [ "$(id -u)" = 0 ]; then as_root=(); as_user=(); else
  as_root=(sudo); as_user=(sudo -u "$(id -un)" --preserve-env=PATH,ELIXIR_ERL_OPTIONS); fi

export MIX_ENV=prod RELEASE_DISTRIBUTION=none
mix release home --overwrite >/dev/null

work=$(mktemp -d)
net=bk$(printf %04x $((RANDOM)))          # namespace and link prefix, unique per run
homes=(alpha beta gamma)
nodes=("${homes[@]}" plain)
declare -A ip=([alpha]=10.77.0.1 [beta]=10.77.0.2 [gamma]=10.77.0.3 [plain]=10.77.0.4)
declare -A release=([alpha]=bakery [beta]=garage [gamma]=school)
declare -A seller_pid beam_pid

cleanup() {
  for h in "${nodes[@]}"; do
    for p in ${beam_pid[$h]:-} ${seller_pid[$h]:-}; do "${as_root[@]}" kill -9 "$p" 2>/dev/null || true; done
    "${as_root[@]}" ip netns del "$net$h" 2>/dev/null || true
    "${as_root[@]}" rm -rf "/etc/netns/$net$h"
  done
  "${as_root[@]}" ip netns del "${net}lan" 2>/dev/null || true
  rm -rf "$work"
}
trap cleanup EXIT
fail() { echo "N2 gate: $*" >&2; exit 1; }

mkdir "$work/rel"
tarballs=(_build/prod/home-*.tar.gz)
[ "${#tarballs[@]}" = 1 ] || fail "expected one home tarball, found: ${tarballs[*]}"
tar -xzf "${tarballs[0]}" -C "$work/rel"
rel="$work/rel/bin/home"

# The network: a bridge in its own namespace, and one namespace per home.
sudo_ip() { "${as_root[@]}" ip "$@"; }
sudo_ip netns add "${net}lan"
sudo_ip -n "${net}lan" link add br0 type bridge
sudo_ip -n "${net}lan" link set br0 up
for h in "${nodes[@]}"; do
  ns="$net$h"
  sudo_ip netns add "$ns"
  sudo_ip link add "$net${h:0:1}0" type veth peer name "$net${h:0:1}1"
  sudo_ip link set "$net${h:0:1}0" netns "${net}lan"
  sudo_ip -n "${net}lan" link set "$net${h:0:1}0" master br0 up
  sudo_ip link set "$net${h:0:1}1" netns "$ns"
  sudo_ip -n "$ns" addr add "${ip[$h]}/24" dev "$net${h:0:1}1"
  sudo_ip -n "$ns" link set "$net${h:0:1}1" up
  sudo_ip -n "$ns" link set lo up
  # ip netns exec mounts /etc/netns/NS/hosts over /etc/hosts.
  "${as_root[@]}" mkdir -p "/etc/netns/$ns"
  { echo "127.0.0.1 localhost"; for o in "${homes[@]}"; do echo "${ip[$o]} $o.bk.test"; done; } |
    "${as_root[@]}" tee "/etc/netns/$ns/hosts" >/dev/null
done

# Runs a command, or StorefrontHost.CLI.main from the release, inside $1's namespace.
in_home() { local h=$1; shift; "${as_root[@]}" ip netns exec "$net$h" "${as_user[@]}" "$@"; }
cli() {
  local h=$1; shift
  in_home "$h" "$rel" eval \
    "StorefrontHost.CLI.main($(python3 -c 'import json,sys; print(json.dumps(sys.argv[1:]))' "$@"))"
}
field() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$1" "$2"; }
actor() { echo "https://$1.bk.test/actor"; }
url() { echo "http://$1.bk.test:4000"; }

start() {
  local h=$1 forms=()
  [ "$h" = alpha ] && forms=(--standalone)
  if [ -s "$work/$h.member.json" ]; then forms+=(--member-cert "$work/$h.member.json"); fi
  rm -f "$work/$h.json"
  cli "$h" home "$(actor "$h")" "${release[$h]}" --dir "$work/$h/seller" --ip "${ip[$h]}" \
    --port 4000 --url "$(url "$h")" --info "$work/$h.json" --revocations "$work/revocations.json" \
    "${forms[@]}" >"$work/$h.log" 2>&1 &
  seller_pid[$h]=$!
  for _ in $(seq 120); do [ -s "$work/$h.json" ] && break; sleep 0.5; done
  [ -s "$work/$h.json" ] || { cat "$work/$h.log" >&2; fail "$h did not start"; }
  beam_pid[$h]=$(field "$work/$h.json" pid)
}

sync_line() { grep -F "sync $(actor "$2"): $3" <<<"$1" >/dev/null || fail "$4"; }
lock_of() { awk -v a="$(actor "$2")" -v r="${release[$2]}" '$1 == a && $2 == r { print $3 }' <<<"$1"; }
kept() { ls -d "$work/$1/buyer"/entitlements/*-"${release[$2]}"; }
link() { sudo_ip -n "${net}lan" link set "$net${1:0:1}0" "$2"; }

for h in "${homes[@]}"; do start "$h"; mkdir -p "$work/$h"; done

# No loopback path: a home serves only on its own address, and the root
# namespace has no route to any home.
for h in "${homes[@]}"; do
  ! in_home "$h" curl -sf --max-time 2 "http://127.0.0.1:4000/" >/dev/null || fail "$h serves on loopback"
  ! curl -sf --max-time 2 "http://${ip[$h]}:4000/" >/dev/null || fail "$h reachable outside the network"
done

# 1. Every home follows, syncs and buys from both others.
for h in "${homes[@]}"; do
  cli "$h" peer init "$work/$h/buyer" "${h^} Home"
  for o in "${homes[@]}"; do
    [ "$o" = "$h" ] && continue
    cli "$h" peer follow "$work/$h/buyer" "$(actor "$o")" "$(url "$o")"
  done
  cli "$h" peer sync "$work/$h/buyer"
done
for h in "${homes[@]}"; do
  for o in "${homes[@]}"; do
    [ "$o" = "$h" ] && continue
    cli "$h" peer buy "$work/$h/buyer" "$(actor "$o")" "${release[$o]}"
  done
  installed=$(cli "$h" peer installed "$work/$h/buyer")
  [ "$(wc -l <<<"$installed")" = 2 ] || fail "$h did not install both"
  others=()
  for o in "${homes[@]}"; do [ "$o" = "$h" ] || others+=("$o"); done
  for o in "${others[@]}"; do
    e=$(kept "$h" "$o")
    cli "$h" verify "$e/entitlement.json" "$e/keys.json" --holder "${h^} Home" \
      --lock "$(lock_of "$installed" "$o")" >/dev/null || fail "$h's entitlement from $o does not verify"
  done
  e=$(kept "$h" "${others[0]}")
  if cli "$h" verify "$e/entitlement.json" "$e/keys.json" --holder "${h^} Home" \
    --lock "$(lock_of "$installed" "${others[1]}")" >/dev/null 2>&1; then
    fail "$h's host accepted an entitlement against another lock"
  fi
done

# 2. A buyer with no Biz-kit buys alpha's standalone product over the network.
p="$work/plain"
mkdir -p "$p"
order=$(in_home plain curl -fsS -X POST "$(url alpha)/checkout" \
  --data-urlencode "release=${release[alpha]}" --data-urlencode "holder=Plain Buyer")
id=$(grep -o 'data-order="[^"]*"' <<<"$order" | cut -d'"' -f2)
token=$(grep -o 'data-token="[^"]*"' <<<"$order" | cut -d'"' -f2)
[ -n "$id" ] && [ -n "$token" ] || fail "alpha's checkout gave the plain buyer no order"
fetch() { in_home plain curl -fsS "${@:3}" "$(url alpha)$1" -o "$p/$2" || fail "the plain buyer could not download $2"; }
fetch "/orders/$id/entitlement" entitlement.json -X POST --data-urlencode "token=$token"
fetch "/orders/$id/package" bundle.json -X POST --data-urlencode "token=$token"
fetch /keys.json keys.json
fetch /member.json member.json
# The buyer's own expectations: alpha's fingerprint by the operator channel,
# the lock the member homes installed; neither comes from the bundle.
alpha_lock=$(lock_of "$(cli beta peer installed "$work/beta/buyer")" alpha)
digest=$(in_home plain bash -c '. scripts/demo-purchase.sh && pin_demo_purchase "$@"' _ \
  "$p/member.json" "$p/keys.json" "$p/entitlement.json" "$(actor alpha)" "$(field "$work/alpha.json" fingerprint)" \
  "$id" "${release[alpha]}" "$alpha_lock" "Plain Buyer" "$p/purchase.json") ||
  fail "the plain buyer could not pin its purchase"
link plain down
! in_home plain curl -sf --max-time 2 "$(url alpha)/" >/dev/null || fail "the plain buyer is still on the network"
check() { in_home plain node scripts/verify-entitlement.mjs --purchase "$p/purchase.json" "$digest" "$p/entitlement.json" "$@"; }
[ "$(check "Plain Buyer" "$alpha_lock")" = ok ] || fail "the plain buyer's entitlement does not verify"
[ "$(check "Eve Shop" "$alpha_lock" || true)" = wrong_holder ] || fail "the plain buyer's check accepted another holder"
[ "$(in_home plain node scripts/install-standalone.mjs --purchase "$p/purchase.json" "$digest" "$p/bundle.json" \
  "Plain Buyer" "$p/${release[alpha]}")" = ok ] || fail "the plain buyer could not install alpha's package"
[ "$(field "$p/${release[alpha]}/installed.json" lock)" = "$alpha_lock" ] ||
  fail "the plain buyer installed another lock than the member homes"

# 3. Beta restarts after SIGKILL with the same key; its peers accept it.
fingerprint=$(field "$work/beta.json" fingerprint)
"${as_root[@]}" kill -9 "${beam_pid[beta]}"
wait "${seller_pid[beta]}" 2>/dev/null || true
start beta
[ "$(field "$work/beta.json" fingerprint)" = "$fingerprint" ] || fail "beta's key changed"
for h in alpha gamma; do
  out=$(cli "$h" peer sync "$work/$h/buyer")
  sync_line "$out" beta ":ok" "$h did not accept beta after its restart"
done

# 4. Partition gamma.
link gamma down
if out=$(cli alpha peer sync "$work/alpha/buyer" 2>&1); then fail "alpha synced a partitioned gamma"; fi
sync_line "$out" beta ":ok" "alpha lost beta during gamma's partition"
sync_line "$out" gamma "{:error, :unreachable}" "alpha's sync of gamma did not fail as unreachable"
grep -q "^$(actor gamma) school " <<<"$(cli alpha peer list "$work/alpha/buyer")" || fail "alpha dropped gamma's listing"
grep -q "^$(actor gamma) school " <<<"$(cli alpha peer installed "$work/alpha/buyer")" || fail "alpha lost gamma's install"
if cli gamma peer sync "$work/gamma/buyer" >/dev/null 2>&1; then fail "gamma reached a peer while partitioned"; fi

# C1 on the cut-off gamma: the local suite and an advisor grant need no network.
c1="$work/gamma/c1"
local_() { cli gamma local "$@"; }
local_ demo-files "$c1/lapsed" >/dev/null
cp -r "$c1/lapsed" "$c1/member"
python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["paid_through"]="2099-01-01"; json.dump(d,open(p,"w"))' \
  "$c1/member/install.json"
for i in lapsed member; do local_ install "$c1/$i" >/dev/null; done
[ "$(local_ suite "$c1/lapsed")" = "$(local_ suite "$c1/member")" ] ||
  fail "a lapsed home's local suite differs from a member's"
for i in lapsed member; do
  local_ grant "$c1/$i" "Bea Books" ledger 2026-12-31 2026-12-17 >/dev/null
  local_ read "$c1/$i" "Bea Books" ledger 2026-12-18 >/dev/null || fail "$i: the on-site read failed"
done
local_ relay "$c1/member" "Bea Books" ledger 2026-12-18 >/dev/null || fail "the member's relay read failed"
out=$(local_ relay "$c1/lapsed" "Bea Books" ledger 2026-12-18 2>&1) && fail "a lapsed home served the relay"
grep -q "refused: :not_member" <<<"$out" || fail "the lapsed relay was refused for another reason: $out"
for i in lapsed member; do
  local_ revoke "$c1/$i" "Bea Books" 2026-12-19 >/dev/null
  out=$(local_ read "$c1/$i" "Bea Books" ledger 2026-12-19 2>&1) && fail "$i: a read after revoke"
  grep -q "refused: :no_grant" <<<"$out" || fail "$i: the read after revoke was refused for another reason"
done

# 5. Heal: every home syncs every peer.
link gamma up
for h in "${homes[@]}"; do
  ok=
  for _ in $(seq 10); do cli "$h" peer sync "$work/$h/buyer" >/dev/null 2>&1 && { ok=1; break; }; sleep 1; done
  [ -n "$ok" ] || fail "$h did not resync after the partition healed"
  [ "$(cli "$h" peer installed "$work/$h/buyer" | wc -l)" = 2 ] || fail "$h lost an install"
done

# 6. The vendor revokes beta from today; the list reaches alpha and gamma
# through their peers, and only beta's new sales stop.
cli alpha vendor revoke "$work/revocations.json" 1 "$(actor beta)" "$(date -u +%F)" >/dev/null
for h in alpha gamma; do
  if out=$(cli "$h" peer sync "$work/$h/buyer" 2>&1); then fail "$h still accepts a revoked beta"; fi
  sync_line "$out" beta "{:error, :revoked}" "$h did not refuse beta's feed as revoked"
  for o in alpha gamma; do
    [ "$o" = "$h" ] || sync_line "$out" "$o" ":ok" "$h lost $o after beta's revocation"
  done
  ! grep -q "^$(actor beta) " <<<"$(cli "$h" peer list "$work/$h/buyer")" || fail "$h still shows beta's listing"
  if cli "$h" peer buy "$work/$h/buyer" "$(actor beta)" "${release[beta]}" >/dev/null 2>&1; then
    fail "$h bought from a revoked beta"
  fi
  grep -q "^$(actor beta) ${release[beta]} " <<<"$(cli "$h" peer installed "$work/$h/buyer")" ||
    fail "$h lost what it bought from beta"
done

# 7. Alpha misses the middle epoch and receives the whole signed prefix.
old_fp=$(field "$work/gamma.json" fingerprint)
first=$(kept alpha gamma)
cp "$first/entitlement.json" "$work/alpha-gamma-first.json"
gamma_lock=$(lock_of "$(cli alpha peer installed "$work/alpha/buyer")" gamma)
"${as_root[@]}" kill "${beam_pid[gamma]}"
wait "${seller_pid[gamma]}" 2>/dev/null || true
middle=$(cli gamma rotate "$work/gamma/seller")
latest=$(cli gamma rotate "$work/gamma/seller")
# The demo vendor is public and only used in this isolated synthetic network.
rows=$(python3 - "$old_fp" "$middle" "$latest" <<'PY'
import json, sys
history = [[1, "demo-1", sys.argv[1]]]
for epoch, line in enumerate(sys.argv[2:], 2):
    ok, key, kid, label, fp = line.split()
    assert (ok, key, label) == ("ok:", "key", "fingerprint")
    history.append([epoch, kid, fp])
print(json.dumps(history))
PY
)
in_home gamma "$rel" eval "
  alias StorefrontHost.{Demo, MemberCert}
  rows = $rows
  today = Date.utc_today()
  cert = MemberCert.issue(\"$(actor gamma)\", List.last(List.last(rows)), Date.add(today, 365),
    14, today, \"biz-kit-demo-vendor\", Demo.signer(Demo.vendor()))
  {:ok, signed} = MemberCert.checkpoint(cert, rows, Demo.signer(Demo.vendor()))
  IO.puts(Jason.encode!(signed))
" >"$work/gamma.member.json"
start gamma
[ "$(field "$work/gamma.json" fingerprint)" != "$old_fp" ] || fail "gamma kept its old key"
out=$(cli alpha peer sync "$work/alpha/buyer" 2>&1) || true
sync_line "$out" gamma ":ok" "alpha did not follow gamma's new key"
cli alpha peer buy "$work/alpha/buyer" "$(actor gamma)" "${release[gamma]}" >/dev/null ||
  fail "alpha could not buy from gamma under its new key"
grep -q "^$(actor gamma) ${release[gamma]} $gamma_lock" <<<"$(cli alpha peer installed "$work/alpha/buyer")" ||
  fail "alpha lost what it bought from gamma"
in_home alpha curl -sf "$(url gamma)/keys.json" >"$work/gamma-keys.json" || fail "gamma serves no keys"
[ "$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))))' "$work/gamma-keys.json")" = 3 ] ||
  fail "gamma does not serve all three keys"
[ "$(find "$first/history" -name entitlement.json | wc -l)" -eq 2 ] ||
  fail "alpha lost a historical purchase"
for receipt in "$first"/history/*/entitlement.json; do
  cli alpha verify "$receipt" "$(dirname "$receipt")/keys.json" --holder "Alpha Home" \
    --lock "$gamma_lock" >/dev/null || fail "archived receipt lost its original key"
done
cli alpha verify "$work/alpha-gamma-first.json" "$work/gamma-keys.json" --holder "Alpha Home" \
  --lock "$gamma_lock" >/dev/null || fail "alpha's first entitlement from gamma no longer verifies"

echo "N2 gate passed"
