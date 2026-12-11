#!/bin/bash
set -euo pipefail
DEVICE="$(xcrun simctl list devices available --json | python3 -c 'import json,sys; print(next(d["udid"] for r,devices in json.load(sys.stdin)["devices"].items() if ".iOS-" in r for d in devices if d["name"].startswith("iPhone")))' )"
xcrun simctl boot "$DEVICE" || xcrun simctl list devices booted | grep -F "$DEVICE"
xcodebuild -quiet -project Larenta.xcodeproj -scheme Larenta -destination "id=$DEVICE" -derivedDataPath build -parallel-testing-enabled NO ONLY_ACTIVE_ARCH=YES ARCHS="$(uname -m)" CODE_SIGNING_ALLOWED=NO test
xcrun simctl bootstatus "$DEVICE" -b
xcrun simctl install "$DEVICE" build/Build/Products/Debug-iphonesimulator/Larenta.app
xcrun simctl launch "$DEVICE" game.larenta.world --verify-game-login
DATA="$(xcrun simctl get_app_container "$DEVICE" game.larenta.world data)"
for attempt in {1..100}; do
  [ -f "$DATA/tmp/larenta-login-ready" ] && break
  sleep 2
done
xcrun simctl io "$DEVICE" screenshot launch.png
test -f "$DATA/tmp/larenta-login-ready"
ditto -c -k --keepParent build/Build/Products/Debug-iphonesimulator/Larenta.app Larenta-Simulator.zip
