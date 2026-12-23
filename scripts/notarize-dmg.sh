#!/usr/bin/env bash
set -euo pipefail

# notarize-dmg.sh — submit a DMG to Apple notary service and staple the ticket.
#
# One-time setup (stores the app-specific password in your keychain so you
# never type it again):
#
#   xcrun notarytool store-credentials cameraman-notary \
#       --apple-id antonio@dpeluche.dev \
#       --team-id NQHHJ85736 \
#       --password <app-specific-password>   # from appleid.apple.com
#
# Usage:
#   ./scripts/notarize-dmg.sh                 # the newest DMG in dist/
#   ./scripts/notarize-dmg.sh path/to.dmg
#   PROFILE=other-profile ./scripts/notarize-dmg.sh path/to.dmg

source "$(dirname "$0")/release-lib.sh"
DMG="${1:-$(latest_dmg)}"

if [[ -z "$DMG" || ! -f "$DMG" ]]; then
  echo "❌ Pass the DMG path: ./scripts/notarize-dmg.sh <file.dmg>" >&2
  exit 1
fi

echo "📤 Submitting $DMG to Apple notary (profile: $PROFILE)…"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait

echo "📎 Stapling ticket…"
xcrun stapler staple "$DMG"

echo "🔎 Validating…"
xcrun stapler validate "$DMG"
spctl -a -t install "$DMG" || die "macOS does not accept $DMG"

echo "✅ Done — $DMG is notarized and stapled."
