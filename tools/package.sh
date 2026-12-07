#!/bin/bash
# Build the addon zip with a TrueLevel/ root folder.
# Usage: tools/package.sh [out.zip]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/TrueLevel.zip}"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/TrueLevel"

copy_addon() {
  local dest="$STAGE/TrueLevel"
  cp "$ROOT/TrueLevel.toc" "$ROOT/TrueLevel.lua" "$ROOT/Slash.lua" \
     "$ROOT/LICENSE" "$ROOT/README.md" "$dest/"
  for d in Core DB Guides UI Locales Textures; do
    if [ -d "$ROOT/$d" ]; then
      cp -R "$ROOT/$d" "$dest/"
    fi
  done
  find "$dest" -name '*.pyc' -delete
  find "$dest" -name '__pycache__' -type d -exec rm -rf {} + 2>/dev/null || true
  find "$dest" -name '.DS_Store' -delete
  # Never ship tests or tools inside the addon folder.
  rm -rf "$dest/tests" "$dest/tools"
}

copy_addon
mkdir -p "$(dirname "$OUT")"
rm -f "$OUT"
( cd "$STAGE" && zip -r -q "$OUT" TrueLevel )
echo "wrote $OUT"
