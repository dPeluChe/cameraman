#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/release-lib.sh"
APP_NAME="CameramanApp"
VOLUME_NAME="Cameraman"
DMG_BASENAME="Cameraman-beta"

# APP_PATH overrides the default (e.g. a notarized .app exported from Xcode Organizer)
SRC_APP="${APP_PATH:-$ROOT/CameramanApp/build/Build/Products/Release/${APP_NAME}.app}"
STAGING="$DIST_DIR/staging"
BG_SRC="$ROOT/docs/branding/dmg-background@2x.jpg"
BG_TMP="$DIST_DIR/dmg-bg.png"

if [[ ! -d "$SRC_APP" ]]; then
  echo "❌ Release build not found at: $SRC_APP" >&2
  echo "   Run: make build" >&2
  exit 1
fi

if ! command -v create-dmg >/dev/null; then
  echo "❌ create-dmg not installed. Install with: brew install create-dmg" >&2
  exit 1
fi

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$SRC_APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$SRC_APP/Contents/Info.plist")
DMG_OUT="$DIST_DIR/${DMG_BASENAME}-${VERSION}.${BUILD}.dmg"

DMG_NEW="$DIST_DIR/new.dmg"
ID="$(developer_id)"
[[ -n "$ID" || ! -f "$DMG_OUT" ]] || die "No Developer ID certificate: refusing to replace $DMG_OUT with an unsigned one"

rm -rf "${STAGING:?}" "${DMG_NEW:?}"
mkdir -p "$STAGING"

# Leftover create-dmg volumes block the next run. Only ours: another project may be packaging right now.
hdiutil info | awk -v dist="$DIST_DIR/" '
  /^image-path/ { ours = index($0, dist) > 0 }
  ours && match($0, /\/Volumes\/dmg\..*/) { print substr($0, RSTART) }
' | while IFS= read -r vol; do hdiutil detach -force "$vol" >/dev/null 2>&1 || true; done
# Remove orphaned temporary read-write DMGs from a previous failed run
rm -f "$DIST_DIR"/rw.*.dmg

# DMG window is 660×464 @1x — preserves the 1.42:1 aspect of the source background.
sips -s format png -z 464 660 "$BG_SRC" --out "$BG_TMP" >/dev/null

cp -R "$SRC_APP" "$STAGING/"

create-dmg \
  --volname "$VOLUME_NAME" \
  --background "$BG_TMP" \
  --window-pos 200 120 \
  --window-size 660 464 \
  --icon-size 128 \
  --icon "${APP_NAME}.app" 180 215 \
  --app-drop-link 480 215 \
  --no-internet-enable \
  "$DMG_NEW" \
  "$STAGING"

rm -rf "${STAGING:?}" "${BG_TMP:?}"

if [[ -n "$ID" ]]; then
  codesign --force --timestamp --sign "$ID" "$DMG_NEW"
else
  echo "⚠️  No Developer ID certificate: the DMG is unsigned and cannot be notarized"
fi
mv -f "$DMG_NEW" "$DMG_OUT"

echo ""
echo "✅ DMG: $DMG_OUT"
echo "   Size: $(du -h "$DMG_OUT" | cut -f1)"
