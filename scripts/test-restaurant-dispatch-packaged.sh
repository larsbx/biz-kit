#!/usr/bin/env bash
# Synthetic acceptance archives only; fresh named loopback databases, no live host.
set -euo pipefail
umask 077
root=$(cd "$(dirname "$0")/.." && pwd)
revision=$(git -C "$root" rev-parse HEAD)
receipts="$root/.artifacts/restaurant-dispatch-packaged/$revision"
mkdir -p "$receipts"
command -v flock >/dev/null
exec 9>"$receipts/run.lock"
flock -n 9 || { echo "Restaurant acceptance is already running at $revision" >&2; exit 1; }
rm -f "$receipts/run/receipt.json" "$receipts/restaurant-release.tar.gz" \
  "$receipts/dispatch-acceptance-release.tar.gz" "$receipts/artifact.sha256"
printf '%s\n' "$revision" > "$receipts/revision.txt"
for tool in python3 mix elixir rustc cargo openssl createdb dropdb tar sha256sum; do
  command -v "$tool" >/dev/null || { echo "Missing tool: $tool" >&2; exit 1; }
done
python3 - <<'PY'
import os
if (os.environ.get("PROCUREMENT_DISPATCH_ACCEPTANCE") != "disposable-local-postgres"
        or os.environ.get("EVENTSTORE_HOST") != "127.0.0.1"
        or not os.environ.get("EVENTSTORE_USERNAME") or not os.environ.get("EVENTSTORE_PASSWORD")):
    raise SystemExit("Explicit disposable IPv4 loopback PostgreSQL credentials and opt-in required")
port = os.environ.get("EVENTSTORE_PORT", "5432")
if not port.isdecimal() or not 1 <= int(port) <= 65535:
    raise SystemExit("Invalid loopback PostgreSQL port")
PY
if [ -n "${SOURCE_REVISION:-}" ]; then test "$SOURCE_REVISION" = "$revision"; fi
paths=(apps config native mix.exs mix.lock tests/restaurant_delivery tests/procurement_mvp \
  scripts/test-restaurant-dispatch-packaged.sh .github/workflows/restaurant-dispatch-packaged.yml)
git -C "$root" diff --quiet HEAD -- "${paths[@]}"
test -z "$(git -C "$root" ls-files --others --exclude-standard -- "${paths[@]}")"
export PYTHONDONTWRITEBYTECODE=1
python3 -m unittest discover -s "$root/tests/restaurant_delivery" -p 'test_*.py' -v \
  2>&1 | tee "$receipts/controls.log"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/apps" "$stage/config"
for app in coop_substrate biz_kit_cluster biz_kit_console task_core order_core restaurant_core \
  fulfillment_core agent_core agent_ops_store group_buy_core inventory_core federation_core \
  federation_service commerce_core scf_core barter_core dispatch_core proof_bank_core \
  procurement_host restaurant_host dispatch biz_kit_identity biz_kit_extension; do
  cp -R "$root/apps/$app" "$stage/apps/"
done
cp "$root/mix.exs" "$root/mix.lock" "$stage/"
cp "$root/config/config.exs" "$root/config/runtime.exs" \
  "$root/config/dispatch_acceptance_runtime.exs" "$stage/config/"
cp -R "$root/native" "$stage/"
printf '[inputs: []]\n' > "$stage/.formatter.exs"
cd "$stage"
{ elixir --version; rustc --version; python3 --version; } > "$receipts/toolchain.txt"
# Keep operational database credentials out of BOTH compiled archives.
without_database=(env -u DATABASE_URL -u EVENTSTORE_USERNAME -u EVENTSTORE_PASSWORD \
  -u EVENTSTORE_HOST -u EVENTSTORE_PORT -u EVENTSTORE_DATABASE -u MIX_TEST_PARTITION)
"${without_database[@]}" MIX_ENV=prod mix deps.get --check-locked 2>&1 | tee "$receipts/prod-deps.log"
"${without_database[@]}" MIX_ENV=prod mix release restaurant 2>&1 | tee "$receipts/restaurant-build.log"
restaurant=_build/prod/rel/restaurant
mkdir "$restaurant/acceptance"
cp "$root/tests/restaurant_delivery/host_peer.exs" "$restaurant/acceptance/"
printf '%s\n' "$revision" > "$restaurant/SOURCE_REVISION"
tar -C _build/prod/rel -czf "$receipts/restaurant-release.tar.gz" restaurant

"${without_database[@]}" MIX_ENV=test mix deps.get --check-locked 2>&1 | tee "$receipts/test-deps.log"
"${without_database[@]}" MIX_ENV=test mix release dispatch_acceptance 2>&1 | tee "$receipts/dispatch-build.log"
peer=_build/test/rel/dispatch_acceptance
mkdir "$peer/acceptance"
cp "$root/tests/procurement_mvp/dispatch_peer.exs" "$peer/acceptance/"
printf '%s\n' "$revision" > "$peer/SOURCE_REVISION"
tar -C _build/test/rel -czf "$receipts/dispatch-acceptance-release.tar.gz" dispatch_acceptance
(cd "$receipts"; sha256sum restaurant-release.tar.gz dispatch-acceptance-release.tar.gz > artifact.sha256)
python3 "$root/tests/restaurant_delivery/packaged_acceptance.py" \
  --restaurant-archive "$receipts/restaurant-release.tar.gz" \
  --dispatch-archive "$receipts/dispatch-acceptance-release.tar.gz" \
  --revision "$revision" --receipts "$receipts/run"
