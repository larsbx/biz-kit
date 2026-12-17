#!/usr/bin/env bash
# Phase C0 of ADR 2026-12-09 (owned software, membership and marketplace):
# "A release installs, verifies its licence and runs with all networking
# disabled." Builds the home release (mix.exs), installs it by unpacking its
# tarball into an empty directory, writes a sample install directory
# (StorefrontHost.Demo.install_files/1, fresh keys only), then, inside a
# network namespace with no interface up:
#
#   1. shows the network is off: no interface but the loopback, which is
#      down, so no TCP connection to an outside address or to localhost;
#   2. installs: the licence and the entitlement verify from files alone;
#   3. runs twice: the saved home is restored, the release runs, and the
#      guidance ledger keeps what each run wrote;
#   4. refuses a tampered licence and a wrong package lock, installing nothing.
#
# Needs unshare(1) and root (it uses sudo when not root). Locally and in CI.
set -euo pipefail
cd "$(dirname "$0")/.."

export MIX_ENV=prod RELEASE_DISTRIBUTION=none
mix release home --overwrite

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/home" "$work/files"
tarballs=(_build/prod/home-*.tar.gz)
[ "${#tarballs[@]}" = 1 ] || { echo "expected one home tarball, found: ${tarballs[*]}" >&2; exit 1; }
tar -xzf "${tarballs[0]}" -C "$work/home"
home="$work/home/bin/home"

"$home" eval "StorefrontHost.Demo.install_files(\"$work/files\")"

if [ "$(id -u)" = 0 ]; then as_root=(); else as_root=(sudo --preserve-env=RELEASE_DISTRIBUTION,HOME); fi
offline() { "${as_root[@]}" unshare --net -- "$@"; }
fail() { echo "C0 gate: $*" >&2; exit 1; }

# 1. The network is off, and the check is not vacuous: it names what it saw.
# /proc/net/dev is per network namespace (/sys/class/net is not remounted).
interfaces=$(offline awk -F: 'NR > 2 { gsub(/ /, "", $1); printf "%s ", $1 }' /proc/net/dev)
[ "$interfaces" = "lo " ] || fail "expected only a loopback, saw: $interfaces"
for target in 1.1.1.1/443 127.0.0.1/4369; do
  if offline bash -c "exec 3<>/dev/tcp/${target}" 2>/dev/null; then fail "connected to $target"; fi
done
echo "network off: interfaces [$interfaces], no TCP to 1.1.1.1:443 or 127.0.0.1:4369"

app() { offline "$home" eval "StorefrontHost.Install.main([\"$1\", \"$2\"])"; }

# 2-3. Install, then run twice from the saved home.
app install "$work/files" | tee "$work/install.out"
grep -q 'licence: :ok' "$work/install.out" || fail "the licence did not verify"
app run "$work/files" | tee "$work/run1.out"
app run "$work/files" | tee "$work/run2.out"
grep -q 'runs: true' "$work/run1.out" && grep -q 'guidance_entries: 2' "$work/run1.out" \
  || fail "the first run did not run the release"
grep -q 'guidance_entries: 4' "$work/run2.out" || fail "the second run did not restore the home"

# 4. A tampered licence and a wrong lock are refused; nothing is installed.
edit() { python3 -c 'import json,sys; p,k,v=sys.argv[1:]; d=json.load(open(p)); d[k]=json.loads(v); json.dump(d,open(p,"w"))' "$@"; }
for case in "licence.json line 2" "install.json lock \"sha256:$(printf '0%.0s' $(seq 64))\""; do
  set -- $case
  bad="$work/bad-$1"
  mkdir "$bad" && cp "$work/files"/{licence,trust,entitlement,keys,install}.json "$bad"
  edit "$bad/$1" "$2" "$3"
  if app install "$bad"; then fail "installed with an altered $1"; fi
  [ ! -e "$bad/home.state" ] || fail "wrote a home with an altered $1"
done

echo "C0 gate passed: installed, verified and ran with networking disabled"
