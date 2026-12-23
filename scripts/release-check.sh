#!/usr/bin/env bash
set -euo pipefail
# Everything `make release` needs, checked before the long build.
source "$(dirname "$0")/release-lib.sh"

command -v create-dmg >/dev/null || die "create-dmg is missing: brew install create-dmg"
[[ -n "$(developer_id)" ]] || die "No Developer ID Application certificate for team $TEAM_ID in the keychain"
xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 \
  || die "Notary profile '$PROFILE' does not work (offline, or not stored). See scripts/notarize-dmg.sh"
version="$(sed -n 's/.*MARKETING_VERSION = \(.*\);/\1/p' "$ROOT/CameramanApp/CameramanApp.xcodeproj/project.pbxproj" | sort -u)"
grep -qF "**Version**: $version " "$ROOT/README.md" || die "README.md does not say version $version, the one in the Xcode project"
if [[ -z "${ALLOW_DIRTY:-}" && -n "$(git -C "$ROOT" status --porcelain)" ]]; then
  die "Uncommitted changes: a release must match a commit (ALLOW_DIRTY=1 to skip)"
fi
echo "✅ Ready: certificate, notary profile and create-dmg; version $version at $(git -C "$ROOT" rev-parse --short HEAD)"
