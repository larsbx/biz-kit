#!/usr/bin/env bash
# Copies formal/vectors/formal_vectors.ex, the canonical vector reader, to
# apps/<app>/test/formal/formal_vectors.ex for every app whose obligation replays vectors
# (formal/registry.json, `--plan vectors`), so the app's link reads nothing outside the app.
#
# Usage: sync_reader.sh [--check]. With --check, nothing is written: exit 1 if a copy is
# missing or differs from the canonical bytes (the audit checks the same bytes, A8).
# Exit 2 on a usage error or an app without a directory.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
check=0
[[ ${1:-} == --check ]] && { check=1; shift; }
(( $# == 0 )) || { echo "usage: $0 [--check]" >&2; exit 2; }
plan=$(python3 -I "$root/scripts/formal_registry_audit.py" --root "$root" --plan vectors) || exit 2
stale=0
for app in $(sed -nE 's/^.* app=([^ ]+) .*$/\1/p' <<<"$plan" | sort -u); do
  [[ -d $root/apps/$app ]] || { echo "apps/$app does not exist" >&2; exit 2; }
  copy=apps/$app/test/formal/formal_vectors.ex
  if (( check )); then
    cmp -s "$here/formal_vectors.ex" "$root/$copy" || { echo "$copy is not formal/vectors/formal_vectors.ex" >&2; stale=1; }
  else
    mkdir -p "$root/$(dirname "$copy")"
    cp "$here/formal_vectors.ex" "$root/$copy"
    echo "synced $copy"
  fi
done
exit "$stale"
