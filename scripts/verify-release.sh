#!/usr/bin/env bash
set -euo pipefail
# Checks what notarization checks, on the app and each nested binary, before uploading anything.
source "$(dirname "$0")/release-lib.sh"

APP="${1:-$ROOT/CameramanApp/build/Build/Products/Release/CameramanApp.app}"
[[ -d "$APP" ]] || die "No app at $APP (run make build)"
codesign --verify --deep --strict "$APP" || die "Broken signature: $APP"

for binary in MacOS/CameramanApp Helpers/cameraman-mcp Helpers/ffmpeg; do
  file="$APP/Contents/$binary"
  [[ -f "$file" ]] || die "Missing $binary"
  archs="$(lipo -archs "$file")"
  [[ "$archs" == *arm64* && "$archs" == *x86_64* ]] || die "$binary is not universal: $archs"
  info="$(codesign -dvv "$file" 2>&1)"
  [[ "$info" == *"Authority=Developer ID Application"* ]] || die "$binary is not signed with Developer ID"
  [[ "$info" == *"Timestamp="* ]] || die "$binary has no secure timestamp"
  [[ "$info" == *"(runtime)"* ]] || die "$binary has no hardened runtime"
  entitlements="$(codesign -d --entitlements - --xml "$file" 2>/dev/null || true)"
  [[ "$entitlements" != *get-task-allow* ]] || die "$binary has get-task-allow (debug entitlement)"
done
echo "✅ Universal, Developer ID, timestamp and hardened runtime: app, cameraman-mcp, ffmpeg"
