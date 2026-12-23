#!/usr/bin/env bash
set -euo pipefail
# Installs the app from a notarized DMG (default: the newest in dist/), replacing the installed one.
#   ./scripts/install-app.sh [file.dmg]      INSTALL_DIR=/other/folder to install elsewhere
source "$(dirname "$0")/release-lib.sh"

INSTALL_DIR="${INSTALL_DIR:-/Applications}"
INSTALL_DIR="${INSTALL_DIR%/}"
APP="$INSTALL_DIR/CameramanApp.app"
NEW="$INSTALL_DIR/.CameramanApp.new.app"
OLD="$INSTALL_DIR/.CameramanApp.old.app"
# A run killed halfway through the swap leaves only the old copy: bring it back before anything can fail.
if [[ -d "$OLD" && ! -d "$APP" ]]; then mv "$OLD" "$APP"; fi

DMG="${1:-$(latest_dmg)}"
[[ -n "$DMG" && -f "$DMG" ]] || die "No DMG in dist/ (run make release)"
xcrun stapler validate "$DMG" >/dev/null 2>&1 || die "$DMG is not notarized (run make notarize)"

# It may be recording: the person closes it, never this script.
# shellcheck disable=SC2009  # pgrep -f would need the path escaped as a regex
if ps -axo comm= | grep -xF "$APP/Contents/MacOS/CameramanApp" >/dev/null; then die "Cameraman is open: quit it, then run make install"; fi

MOUNT="$(mktemp -d)"
cleanup() {
  hdiutil detach "$MOUNT" >/dev/null 2>&1 || true
  rmdir "$MOUNT" 2>/dev/null || true
  rm -rf "${NEW:?}"
  if [[ -d "$APP" ]]; then rm -rf "${OLD:?}"; elif [[ -d "$OLD" ]]; then mv "$OLD" "$APP"; fi
}
trap cleanup EXIT

hdiutil attach -nobrowse -readonly -mountpoint "$MOUNT" "$DMG" >/dev/null 2>&1 || die "Could not mount $DMG"
rm -rf "${NEW:?}"
ditto "$MOUNT/CameramanApp.app" "$NEW"
codesign --verify --deep --strict "$NEW" || die "The copied app is damaged"
spctl -a -t exec "$NEW" 2>/dev/null || die "macOS does not accept the app"

if [[ -d "$APP" ]]; then rm -rf "${OLD:?}"; mv "$APP" "$OLD"; fi
mv "$NEW" "$APP"
rm -rf "${OLD:?}"
echo "✅ Installed $APP ($(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist"), build $(plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist"))"
