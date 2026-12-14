#!/bin/bash
set -euo pipefail
DEVICE="$(xcrun simctl list devices available --json | python3 -c '
import json, os, sys
runtime = os.environ.get("LARENTA_SIM_RUNTIME")
for key, devices in json.load(sys.stdin)["devices"].items():
    if ".iOS-" in key and (not runtime or key == runtime):
        for device in devices:
            if device["name"].startswith("iPhone"):
                print(device["udid"])
                sys.exit(0)
sys.exit("Install an iPhone Simulator runtime in Xcode Settings.")
')"
xcrun simctl boot "$DEVICE" || xcrun simctl list devices booted | grep -F "$DEVICE"
xcrun simctl bootstatus "$DEVICE" -b
RESULT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/larenta-storekit.XXXXXX")"
echo "StoreKit test evidence: $RESULT_DIR/StoreKit.xcresult"
if ! xcodebuild -project Larenta.xcodeproj -scheme Larenta -destination "id=$DEVICE" \
  -derivedDataPath build -resultBundlePath "$RESULT_DIR/StoreKit.xcresult" \
  -parallel-testing-enabled NO -test-timeouts-enabled YES \
  -default-test-execution-time-allowance 120 -maximum-test-execution-time-allowance 180 \
  ONLY_ACTIVE_ARCH=YES ARCHS="$(uname -m)" test; then
  if [ -d "$RESULT_DIR/StoreKit.xcresult" ]; then
    ditto -c -k --keepParent "$RESULT_DIR/StoreKit.xcresult" StoreKit-result.zip
  fi
  exit 1
fi
xcrun simctl install "$DEVICE" build/Build/Products/Debug-iphonesimulator/Larenta.app
xcrun simctl launch "$DEVICE" game.larenta.world --verify-game-login
DATA="$(xcrun simctl get_app_container "$DEVICE" game.larenta.world data)"
for attempt in {1..100}; do
  [ -f "$DATA/tmp/larenta-login-ready" ] && break
  sleep 2
done
xcrun simctl io "$DEVICE" screenshot launch.png
if [ -f "$DATA/tmp/larenta-login-status" ]; then
  cat "$DATA/tmp/larenta-login-status"
  echo
fi
test "$(cat "$DATA/tmp/larenta-login-ready")" = apple-request-ready
echo "Apple sign-in native challenge checks passed"
ditto -c -k --keepParent build/Build/Products/Debug-iphonesimulator/Larenta.app Larenta-Simulator.zip
