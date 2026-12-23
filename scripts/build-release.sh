#!/usr/bin/env bash
set -euo pipefail
# Universal Release build signed with Developer ID, the only signature Apple notarizes.
source "$(dirname "$0")/release-lib.sh"

ID="$(developer_id)"
[[ -n "$ID" ]] || die "No Developer ID Application certificate for team $TEAM_ID (use make build-arm for a local build)"

# CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO keeps get-task-allow out; notarization rejects it.
xcodebuild -project "$ROOT/CameramanApp/CameramanApp.xcodeproj" -scheme CameramanApp -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$ROOT/CameramanApp/build" \
  ONLY_ACTIVE_ARCH=NO ARCHS="arm64 x86_64" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$ID" DEVELOPMENT_TEAM="$TEAM_ID" PROVISIONING_PROFILE_SPECIFIER= \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO OTHER_CODE_SIGN_FLAGS=--timestamp \
  clean build
