#!/usr/bin/env bash
# Gate N3 of docs/roadmap.md: "A buyer with no Biz-kit downloads the
# standalone package itself, checks its lock and runtime licence, and
# installs and runs it." Sellers run from the `home` release; the buyer has
# curl, Node and an independently provisioned verifier.
#
#   1. Acme sells `clinic` in standalone form from a directory; the buyer
#      checks out over HTTP, fetches its entitlement and then its bundle
#      (POST /orders/:id/package: package, runtime licence, entitlement),
#      the seller's keys and certificate; a wrong token is refused;
#   2. Acme is killed with SIGKILL and restarted on its directory, and the
#      same order's bundle downloads byte for byte the same;
#   3. with every seller gone, scripts/install-standalone.mjs checks the
#      bundle (lock, components, entitlement, licence) and installs it, for
#      running `clinic` only;
#   4. it refuses, writing nothing, a changed component, another seller's
#      sound package substituted into the bundle, an install for another
#      holder, and an install over a staging directory an interrupted one
#      left.
#
# Locally and in CI (the network-home job of the storefront_host workflow).
set -euo pipefail
cd "$(dirname "$0")/.."

work=$(mktemp -d)
declare -A beam=()
cleanup() {
  for p in "${beam[@]}"; do kill -9 "$p" 2>/dev/null || true; done
  rm -rf "$work"
}
trap cleanup EXIT
fail() { echo "N3 gate: $*" >&2; exit 1; }

. scripts/home-release-lib.sh
. scripts/demo-purchase.sh
build_home_release

acme=https://acme.example/actor
bakery=https://bakery.example/actor
declare -A port=([acme]=$(free_port) [bakery]=$(free_port))

# start NAME ACTOR RELEASE [ARGS...]: a standalone-selling home on its port.
start() {
  local name=$1 actor=$2 release=$3
  shift 3
  rm -f "$work/$name.json"
  cli home "$actor" "$release" --standalone --port "${port[$name]}" --info "$work/$name.json" "$@" \
    >"$work/$name.log" 2>&1 &
  for _ in $(seq 120); do [ -s "$work/$name.json" ] && break; sleep 0.5; done
  [ -s "$work/$name.json" ] || { cat "$work/$name.log" >&2; fail "$name did not start"; }
  beam[$name]=$(field "$work/$name.json" pid)
}

stop() {
  kill -9 "${beam[$1]}"
  unset "beam[$1]"
  for _ in $(seq 40); do curl -sf "http://127.0.0.1:${port[$1]}/" >/dev/null || return 0; sleep 0.25; done
  fail "$1 still answers after SIGKILL"
}

# buy NAME RELEASE HOLDER OUT: checkout, entitlement, then the bundle as OUT.
buy() {
  local url="http://127.0.0.1:${port[$1]}" order id token
  order=$(curl -sf -X POST "$url/checkout" --data-urlencode "release=$2" --data-urlencode "holder=$3")
  id=$(grep -o 'data-order="[^"]*"' <<<"$order" | cut -d'"' -f2)
  token=$(grep -o 'data-token="[^"]*"' <<<"$order" | cut -d'"' -f2)
  [ -n "$id" ] && [ -n "$token" ] || fail "checkout at $1 gave no order"
  curl -sf -X POST "$url/orders/$id/entitlement" --data-urlencode "token=$token" >/dev/null
  curl -sf -X POST "$url/orders/$id/package" --data-urlencode "token=$token" >"$4"
  echo "$id $token"
}

# 1. Acme sells clinic standalone; Bakery sells school standalone.
start acme "$acme" clinic --dir "$work/acme"
start bakery "$bakery" school
b="$work/buyer"
mkdir "$b"
# The fixture uses the operator channel for the expected fingerprint and
# the demo release definition for the lock. Neither comes from the bundle.
fp=$(field "$work/acme.json" fingerprint)
lock=$("$home" eval 'IO.puts(StorefrontHost.Demo.fingerprint("clinic"))')
read -r id token < <(buy acme clinic "Plain Buyer" "$b/bundle.json")
buy bakery school "Plain Buyer" "$b/other.json" >/dev/null
acme_url="http://127.0.0.1:${port[acme]}"
curl -sf "$acme_url/keys.json" >"$b/keys.json"
curl -sf "$acme_url/member.json" >"$b/member.json"
curl -sf -X POST "$acme_url/orders/$id/entitlement" --data-urlencode "token=$token" >"$b/receipt.json"
digest=$(pin_demo_purchase "$b/member.json" "$b/keys.json" "$b/receipt.json" \
  "$acme" "$fp" "$id" clinic "$lock" "Plain Buyer" "$b/purchase.json")
curl -sf "http://127.0.0.1:${port[bakery]}/keys.json" >"$b/other-keys.json"
if pin_demo_purchase "$b/member.json" "$b/other-keys.json" "$b/receipt.json" \
  "$acme" "$fp" "$id" clinic "$lock" "Plain Buyer" "$b/wrong.json"; then
  fail "accepted a different seller key"
fi
[ ! -e "$b/wrong.json" ] || fail "saved a refused purchase"
status=$(curl -s -o /dev/null -w '%{http_code}' -X POST "$acme_url/orders/$id/package" --data-urlencode token=wrong)
[ "$status" = 403 ] || fail "a wrong token got $status, not 403"

# 2. SIGKILL and restart: the same bundle.
stop acme
start acme "$acme" clinic --dir "$work/acme"
curl -sf -X POST "$acme_url/orders/$id/package" --data-urlencode "token=$token" |
  cmp -s - "$b/bundle.json" || fail "the order's bundle changed across a restart"

# 3. Every seller gone: check and install from buyer records and bundle.
stop acme
stop bakery
install() { node scripts/install-standalone.mjs --purchase "$b/purchase.json" "$digest" "$1" "$2" "$3"; }
[ "$(install "$b/bundle.json" "Plain Buyer" "$b/clinic")" = ok ] || fail "the genuine bundle did not install"
python3 - "$b" <<'PY' || fail "the install is not the package's"
import base64, hashlib, json, os, sys
b = sys.argv[1]
bundle, installed = json.load(open(f"{b}/bundle.json")), json.load(open(f"{b}/clinic/installed.json"))
assert installed["product"] == "clinic" and installed["holder"] == "Plain Buyer" and installed["permits"] == ["run"]
assert installed["lock"] == bundle["package"]["release"]["manifest_sha256"] == bundle["entitlement"]["lock"]
for pin in bundle["package"]["pins"]:
    data = open(f"{b}/clinic/components/{pin['app']}", "rb").read()
    assert hashlib.sha256(data).hexdigest() == pin["sha256"]
assert sorted(os.listdir(f"{b}/clinic/components")) == sorted(p["app"] for p in bundle["package"]["pins"])
PY

# 4. Refusals, each leaving no install behind.
python3 - "$b" <<'PY'
import base64, json, sys
b = sys.argv[1]
bundle, other = json.load(open(f"{b}/bundle.json")), json.load(open(f"{b}/other.json"))
changed = json.loads(json.dumps(bundle))
app = next(iter(changed["package"]["payloads"]))
changed["package"]["payloads"][app] = base64.b64encode(b"a different build").decode()
json.dump(changed, open(f"{b}/changed.json", "w"))
json.dump({**bundle, "package": other["package"]}, open(f"{b}/substituted.json", "w"))
PY
refused() {
  local verdict
  verdict=$(install "$1" "$2" "$b/refused" || true)
  [ "$verdict" = "$3" ] || fail "$1 for $2: $verdict, not $3"
  [ ! -e "$b/refused" ] && [ ! -e "$b/refused.partial" ] || fail "a refused install left files"
}
refused "$b/changed.json" "Plain Buyer" component
refused "$b/substituted.json" "Plain Buyer" entitlement
refused "$b/bundle.json" "Eve Shop" entitlement

# A staging directory left by an interrupted install is never reused: what
# lies in it was not checked.
mkdir -p "$b/again.partial/components"
echo unchecked >"$b/again.partial/components/extra"
if install "$b/bundle.json" "Plain Buyer" "$b/again" >/dev/null 2>&1; then
  fail "an install reused a leftover staging directory"
fi
[ ! -e "$b/again" ] || fail "an install over a leftover staging directory left files"

echo "N3 gate passed"
