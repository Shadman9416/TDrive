#!/usr/bin/env bash
# Run the Flutter live tests against the real Go bridge on throwaway dirs.
# Never touches real drive data or Telegram.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PATH="$PATH:/usr/local/go/bin:/opt/flutter/bin"
export FLUTTER_ALLOW_ROOT=true
work="$(mktemp -d)"
trap 'kill "${pid:-0}" 2>/dev/null || true; rm -rf "$work"' EXIT
go build -o "$work/bridge" ./cmd/tdrive-bridge
mkfifo "$work/out"
"$work/bridge" --data-dir "$work/data" --cache-dir "$work/cache" >"$work/out" 2>"$work/err" &
pid=$!
IFS= read -r line <"$work/out"
export BRIDGE_URL="http://127.0.0.1:$(echo "$line" | python3 -c 'import sys,json;print(json.load(sys.stdin)["port"])')"
export BRIDGE_TOKEN="$(echo "$line" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')"
cd flutter_app
flutter test --tags live test/live
