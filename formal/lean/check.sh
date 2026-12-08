#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
scratch=$(mktemp -d "${RUNNER_TEMP:-/tmp}/bizkit-lean-check.XXXXXX")
trap 'rm -rf "$scratch"' EXIT
python3 proof_ci.py local --output "$scratch/logs"
