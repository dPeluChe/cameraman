#!/bin/bash
# Speed and memory of preview frames, MP4 export and GIF export on one project, as a markdown table.
#   CAMERAMAN_PROJECTS_DIR=<library copy> ./scripts/bench.sh <projectId> [runs=3] [phases="preview export gif"]
# Use a copy of a library: exports write into the project's renders/. Compare the table before and after a change.
set -euo pipefail
PROJECT="${1:?usage: bench.sh <projectId> [runs] [phases]}"
RUNS="${2:-3}"
PHASES="${3:-preview export gif}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
: "${CAMERAMAN_PROJECTS_DIR:?set CAMERAMAN_PROJECTS_DIR to a copy of a library, not your real one}"

swift build -c release --package-path "$ROOT/EngineKit" --product cameraman-bench >/dev/null 2>&1 || { echo "cameraman-bench did not build" >&2; exit 1; }
BENCH="$(swift build -c release --package-path "$ROOT/EngineKit" --show-bin-path)/cameraman-bench"

echo "| Phase | Runs | Median time | Frames/s | Peak memory | Memory at end |"
echo "|---|---|---|---|---|---|"
for phase in $PHASES; do
  lines=()
  for _ in $(seq "$RUNS"); do lines+=("$("$BENCH" "$PROJECT" "$phase")"); done
  printf '%s\n' "${lines[@]}" | python3 -c '
import json, statistics, sys
rows = [json.loads(line) for line in sys.stdin if line.strip()]
med = lambda key: statistics.median(r[key] for r in rows) if key in rows[0] else None
fps = med("fps")
print("| %s | %d | %.1f s | %s | %.0f MB | %.0f MB |" % (rows[0]["phase"], len(rows), med("seconds"),
      "%.1f" % fps if fps else "", med("peakMB"), med("endMB")))'
done
