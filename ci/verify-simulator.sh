#!/bin/bash
set -euo pipefail
DEVICE="$(xcrun simctl list devices available --json | python3 -c 'import json,sys; print(next(d["udid"] for r,devices in json.load(sys.stdin)["devices"].items() if ".iOS-" in r for d in devices if d["name"].startswith("iPhone")))' )"
xcrun simctl boot "$DEVICE" || xcrun simctl list devices booted | grep -F "$DEVICE"
xcrun simctl bootstatus "$DEVICE" -b
xcodebuild -project Larenta.xcodeproj -scheme Larenta -destination "id=$DEVICE" \
  -derivedDataPath build -resultBundlePath StoreKit.xcresult \
  -parallel-testing-enabled NO -test-timeouts-enabled YES \
  -default-test-execution-time-allowance 120 -maximum-test-execution-time-allowance 180 \
  ONLY_ACTIVE_ARCH=YES ARCHS="$(uname -m)" test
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
