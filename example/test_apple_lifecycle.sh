#!/usr/bin/env bash
set -euo pipefail
if [[ $1 == ios ]]; then
  device=$2
  bundle=com.example.example
  xcrun simctl install "$device" build/ios/iphonesimulator/Runner.app
  data=$(xcrun simctl get_app_container "$device" "$bundle" data)
  log="$data/tmp/analytics.log"
  SIMCTL_CHILD_APTABASE_SMOKE_LOG="$log" xcrun simctl launch "$device" "$bundle"
  hide() { xcrun simctl launch "$device" com.apple.Preferences; }
  show() { xcrun simctl launch "$device" "$bundle"; }
else
  log="$HOME/Library/Containers/com.example.example/Data/analytics-$$.log"
  export APTABASE_SMOKE_LOG="$log"
  build/macos/Build/Products/Debug/example.app/Contents/MacOS/example &
  app=$!
  trap 'kill "$app" || true' EXIT
  hide() { swift -e "import AppKit; print(NSRunningApplication(processIdentifier: $app)!.hide())"; }
  show() { swift -e "import AppKit; print(NSRunningApplication(processIdentifier: $app)!.unhide())"; }
fi
wait_for() {
  for _ in {1..120}; do
    if [[ -f $log ]] && grep -Fxq "$1" "$log"; then return; fi
    sleep 0.25
  done
  cat "$log" || true
  exit 1
}
wait_for 'smoke_ready manual 1'
hide
wait_for 'app_background automatic 1'
show
wait_for 'app_foreground automatic 1'
cat "$log"
diff -u <(printf '%s\n' 'app_background automatic 1' 'app_foreground automatic 1') <(grep -E '^app_(background|foreground) ' "$log")
