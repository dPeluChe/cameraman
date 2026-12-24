#!/usr/bin/env bash
set -euo pipefail
# Everything `make release` needs, checked before the long build.
source "$(dirname "$0")/release-lib.sh"

command -v create-dmg >/dev/null || die "create-dmg is missing: brew install create-dmg"
[[ -n "$(developer_id)" ]] || die "No Developer ID Application certificate for team $TEAM_ID in the keychain"
xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 \
  || die "Notary profile '$PROFILE' does not work (offline, or not stored). See scripts/notarize-dmg.sh"
FFMPEG="$ROOT/Vendor/ffmpeg/ffmpeg"
if [[ -x "$FFMPEG" ]]; then
  archs="$(lipo -archs "$FFMPEG")"
  [[ "$archs" == *arm64* && "$archs" == *x86_64* ]] || die "Vendor/ffmpeg/ffmpeg is not universal: scripts/build-ffmpeg.sh"
  "$FFMPEG" -hide_banner -muxers 2>/dev/null | grep -w gif >/dev/null || die "Vendor/ffmpeg/ffmpeg has no GIF writer: scripts/build-ffmpeg.sh"
fi
version="$(sed -n 's/.*MARKETING_VERSION = \(.*\);/\1/p' "$ROOT/CameramanApp/CameramanApp.xcodeproj/project.pbxproj" | sort -u)"
grep -qF "**Version**: $version " "$ROOT/README.md" || die "README.md does not say version $version, the one in the Xcode project"
[[ "$(sed -n 's/.*ReleaseNotes(version: "\([^"]*\)".*/\1/p' "$ROOT/App/Sources/Cameraman/ReleaseNotes.swift" | sed -n 1p)" == "$version" ]] \
  || die "The first entry in ReleaseNotes.swift is not $version: What's New would not show it after the update"
if [[ -z "${ALLOW_DIRTY:-}" && -n "$(git -C "$ROOT" status --porcelain)" ]]; then
  die "Uncommitted changes: a release must match a commit (ALLOW_DIRTY=1 to skip)"
fi
echo "✅ Ready: certificate, notary profile and create-dmg; version $version at $(git -C "$ROOT" rev-parse --short HEAD) ($(git -C "$ROOT" branch --show-current))"
