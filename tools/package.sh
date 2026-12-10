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
  cp "$ROOT/TrueLevel.toc" "$ROOT/TrueLevel.lua" "$ROOT/Slash.lua" "$ROOT/Bindings.xml" \
     "$ROOT/LICENSE" "$ROOT/README.md" "$ROOT/CHANGELOG.md" "$dest/"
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
if command -v zip >/dev/null 2>&1; then
  ( cd "$STAGE" && zip -r -q "$OUT" TrueLevel )
else
  # No zip binary (e.g. Git Bash on Windows): use Python's zipfile instead.
  PY=""
  for c in python3 python; do
    if command -v "$c" >/dev/null 2>&1 && "$c" -c 'import zipfile' >/dev/null 2>&1; then
      PY="$c"; break
    fi
  done
  if [ -z "$PY" ]; then
    echo "package.sh: need zip or python to build $OUT" >&2
    exit 127
  fi
  ( cd "$STAGE" && "$PY" - "$OUT" <<'PYEOF'
import os, sys, zipfile
out = sys.argv[1]
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for base, dirs, files in os.walk("TrueLevel"):
        dirs.sort()
        for name in sorted(files):
            path = os.path.join(base, name)
            z.write(path, path.replace(os.sep, "/"))
PYEOF
  )
fi
echo "wrote $OUT"
