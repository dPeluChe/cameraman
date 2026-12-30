#!/usr/bin/env bash
# Fails when a production Swift file passes the limit in docs/CONVENTIONS.md. Tests are exempt.
set -euo pipefail
cd "$(dirname "$0")/.."

LIMIT=400
checked=0
over=0
while IFS= read -r -d '' file; do
  [ -f "$file" ] || continue
  checked=$((checked + 1))
  lines=$(awk 'END { print NR }' "$file")
  if [ "$lines" -gt "$LIMIT" ]; then
    echo "$file: $lines lines (limit $LIMIT)"
    over=$((over + 1))
  fi
done < <(git ls-files -z --cached --others --exclude-standard -- '*.swift' ':(exclude,glob)**/Tests/**')

if [ "$checked" -eq 0 ]; then
  echo "No production Swift files found: the check is looking in the wrong place."
  exit 1
fi
if [ "$over" -gt 0 ]; then
  echo "$over of $checked files over the limit. Split them by responsibility (Type+Topic.swift)."
  exit 1
fi
echo "$checked production Swift files, all within $LIMIT lines."
