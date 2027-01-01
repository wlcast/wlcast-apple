#!/usr/bin/env bash
set -euo pipefail

# Download and unpack wlcast-ffi-apple-xcframework.zip from wlcast/wlcast Releases
# into Vendor/WlcastFFI so SwiftPM and Xcode can build WlcastAppleKit / WlcastAppleApp.
#
# Usage: scripts/fetch-sdk.sh [release_tag]

TAG="${1:-v0.1.0-dev}"
DEST="Vendor/WlcastFFI"
ZIP_URL="https://github.com/wlcast/wlcast/releases/download/${TAG}/wlcast-ffi-apple-xcframework.zip"
TMP_ZIP="$(mktemp -t wlcast-apple-sdk.XXXXXX.zip)"

trap 'rm -f "$TMP_ZIP"' EXIT

echo "==> Downloading WlcastFFI Apple XCFramework (${TAG})"
curl -fLsS --retry 3 --retry-delay 2 "$ZIP_URL" -o "$TMP_ZIP"

rm -rf "$DEST"
mkdir -p "$DEST"
unzip -q "$TMP_ZIP" -d "$DEST"

test -f "$DEST/Package.swift"
test -d "$DEST/WlcastFFI.xcframework"
echo "==> Installed WlcastFFI SDK into $DEST"
