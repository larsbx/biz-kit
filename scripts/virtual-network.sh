#!/usr/bin/env bash
# Gate N2 of docs/roadmap.md: "Three or more homes, each with its own address
# on a virtual network, buy from each other with no loopback path, and
# recover from a peer restart and a partition."
#
# Builds the `home` release and starts three homes, alpha, beta and gamma,
# each in its own network namespace with one virtual ethernet link to a
# shared bridge (in a fourth namespace) and its own address, 10.77.0.1-3.
# Each namespace resolves the others by name (alpha.bk.test, ...) from its
# own hosts file. A home has no route to the others but over the bridge,
# serves only on its own address, and every command, seller or buyer, runs
# from the release inside its home's namespace. Then:
#
#   1. each home follows the other two by membership certificate, syncs, and
#      buys and installs both of their releases: six purchases;
#   2. beta is killed with SIGKILL and restarted on its directory; it keeps
#      its key, and alpha and gamma sync it again and accept its feed;
#   3. gamma's link is taken down: alpha's sync reaches beta and not gamma,
#      and alpha keeps gamma's listing and install; gamma reaches nobody;
#   4. the link comes back up and every home syncs every peer again.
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
declare -A ip=([alpha]=10.77.0.1 [beta]=10.77.0.2 [gamma]=10.77.0.3)
declare -A release=([alpha]=bakery [beta]=garage [gamma]=school)
declare -A seller_pid beam_pid

cleanup() {
  for h in "${homes[@]}"; do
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
for h in "${homes[@]}"; do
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

# Runs StorefrontHost.CLI.main from the release inside home $1's namespace.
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
  local h=$1
  rm -f "$work/$h.json"
  cli "$h" home "$(actor "$h")" "${release[$h]}" --dir "$work/$h/seller" --ip "${ip[$h]}" \
    --port 4000 --url "$(url "$h")" --info "$work/$h.json" >"$work/$h.log" 2>&1 &
  seller_pid[$h]=$!
  for _ in $(seq 120); do [ -s "$work/$h.json" ] && break; sleep 0.5; done
  [ -s "$work/$h.json" ] || { cat "$work/$h.log" >&2; fail "$h did not start"; }
  beam_pid[$h]=$(field "$work/$h.json" pid)
}

sync_line() { grep -F "sync $(actor "$2"): $3" <<<"$1" >/dev/null || fail "$4"; }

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
  [ "$(cli "$h" peer installed "$work/$h/buyer" | wc -l)" = 2 ] || fail "$h did not install both"
done

# 2. Beta restarts after SIGKILL with the same key; its peers accept it.
fingerprint=$(field "$work/beta.json" fingerprint)
"${as_root[@]}" kill -9 "${beam_pid[beta]}"
wait "${seller_pid[beta]}" 2>/dev/null || true
start beta
[ "$(field "$work/beta.json" fingerprint)" = "$fingerprint" ] || fail "beta's key changed"
for h in alpha gamma; do
  out=$(cli "$h" peer sync "$work/$h/buyer")
  sync_line "$out" beta ":ok" "$h did not accept beta after its restart"
done

# 3. Partition gamma.
sudo_ip -n "${net}lan" link set "${net}g0" down
if out=$(cli alpha peer sync "$work/alpha/buyer" 2>&1); then fail "alpha synced a partitioned gamma"; fi
sync_line "$out" beta ":ok" "alpha lost beta during gamma's partition"
sync_line "$out" gamma "{:error, :unreachable}" "alpha's sync of gamma did not fail as unreachable"
cli alpha peer list "$work/alpha/buyer" | grep -q "^$(actor gamma) school " || fail "alpha dropped gamma's listing"
cli alpha peer installed "$work/alpha/buyer" | grep -q "^$(actor gamma) school " || fail "alpha lost gamma's install"
if cli gamma peer sync "$work/gamma/buyer" >/dev/null 2>&1; then fail "gamma reached a peer while partitioned"; fi

# 4. Heal: every home syncs every peer.
sudo_ip -n "${net}lan" link set "${net}g0" up
for h in "${homes[@]}"; do
  ok=
  for _ in $(seq 10); do cli "$h" peer sync "$work/$h/buyer" >/dev/null 2>&1 && { ok=1; break; }; sleep 1; done
  [ -n "$ok" ] || fail "$h did not resync after the partition healed"
  [ "$(cli "$h" peer installed "$work/$h/buyer" | wc -l)" = 2 ] || fail "$h lost an install"
done

echo "N2 gate passed"
