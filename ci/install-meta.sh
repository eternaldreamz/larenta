#!/bin/bash
set -euo pipefail
version=19.0.1
archive="$(mktemp)"
trap 'rm -f "$archive"' EXIT
curl -fsSL --retry 3 "https://github.com/meta/facebook-ios-sdk/releases/download/v$version/FacebookSDK-Static_XCFramework.zip" -o "$archive"
echo "3ac258f3059696746a2b50d858746d7e8b792da7d95c08ee80b508021bbac4bc  $archive" | shasum -a 256 -c -
mkdir -p Vendor
for kit in FBSDKCoreKit FBSDKCoreKit_Basics FBAEMKit; do
  unzip -qo "$archive" "XCFrameworks/$kit.xcframework/*" -d Vendor
  ditto "Vendor/XCFrameworks/$kit.xcframework" "Vendor/$kit.xcframework"
done
if [[ -n "${META_CLIENT_TOKEN:-}" ]]; then
  python3 - <<'PY'
import os, plistlib
from pathlib import Path
p = Path("Larenta-Info.plist")
config = plistlib.loads(p.read_bytes())
config["FacebookClientToken"] = os.environ["META_CLIENT_TOKEN"]
p.write_bytes(plistlib.dumps(config, sort_keys=False))
PY
fi
