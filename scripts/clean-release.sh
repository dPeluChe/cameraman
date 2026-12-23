#!/usr/bin/env bash
set -euo pipefail
# Removes what a build leaves behind and says how much it freed. Keeps the DMGs in dist/.
#   --all  also the DMGs and build/ (the Debug build agents use)
source "$(dirname "$0")/release-lib.sh"

TARGETS=("$ROOT/CameramanApp/build" "$DIST_DIR/staging" "$DIST_DIR/dmg-bg.png")
if [[ "${1:-}" == "--all" ]]; then TARGETS+=("$DIST_DIR" "$ROOT/build"); fi

freed=0
for target in "${TARGETS[@]}"; do
  [[ -e "$target" ]] || continue
  size="$(du -sk "$target" | cut -f1)"
  rm -rf "${target:?}"
  freed=$((freed + size))
  echo "🧹 ${target#"$ROOT"/}: $((size / 1024)) MB"
done
echo "✅ Freed $((freed / 1024)) MB"
