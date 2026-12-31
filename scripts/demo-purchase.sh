# For the three demo gates only. The public fixture key is Demo.trust/0.
# Production buyers must provision their own vendor trust independently.
pin_demo_purchase() {
  local scripts
  scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
  node "$scripts/pin-purchase.mjs" "$1" "$2" "$3" \
    biz-kit-demo-vendor '/RckOFqgx1tk+3jNYC+h2ZH96/drE8WO1wLqyDXp9hg=' "${@:4}"
}
