#!/usr/bin/env bash
# Shared by the release scripts; source it.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT/dist"
TEAM_ID="${TEAM_ID:-NQHHJ85736}"
PROFILE="${PROFILE:-cameraman-notary}"

die() { echo "❌ $*" >&2; exit 1; }

# SHA-1 of the Developer ID certificate, or nothing. SIGN_ID overrides it.
developer_id() {
  if [[ -n "${SIGN_ID:-}" ]]; then echo "$SIGN_ID"; return; fi
  security find-identity -v -p codesigning | awk -v team="($TEAM_ID)" '/Developer ID Application/ && index($0, team) && !id { id = $2 } END { print id }'
}

latest_dmg() {
  local newest="" file
  for file in "$DIST_DIR"/Cameraman-beta-*.dmg; do
    [[ -f "$file" ]] || continue
    if [[ -z "$newest" || "$file" -nt "$newest" ]]; then newest="$file"; fi
  done
  echo "$newest"
}
