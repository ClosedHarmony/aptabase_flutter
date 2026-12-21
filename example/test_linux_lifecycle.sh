#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
log=$(mktemp)
export APTABASE_SMOKE_LOG="$log"
build/linux/x64/debug/bundle/example &
app=$!
cleanup() {
  kill "$app" 2>/dev/null || true
  cat "$log"
  rm -f "$log"
}
trap cleanup EXIT
wait_for_event() {
  for _ in {1..150}; do
    kill -0 "$app"
    if grep -Fxq "$1" "$log"; then return; fi
    sleep 0.2
  done
  echo "Missing $1" >&2
  exit 1
}
wait_for_event 'smoke_ready manual 1'
window=$(timeout 15 xdotool search --sync --onlyvisible --limit 1 --pid "$app")
timeout 15 xdotool windowactivate --sync "$window"
timeout 15 xdotool windowminimize --sync "$window"
wait_for_event 'app_background automatic 1'
timeout 15 xdotool windowactivate --sync "$window"
wait_for_event 'app_foreground automatic 1'
diff -u <(printf '%s\n' 'app_background automatic 1' 'app_foreground automatic 1') \
  <(grep -E '^app_(background|foreground) ' "$log")
