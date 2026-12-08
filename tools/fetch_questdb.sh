#!/bin/sh
# Download QuestieDB Forever inputs for tools/build_questdb.lua.
# Usage: tools/fetch_questdb.sh [dest]
set -e
DEST="${1:-/tmp/qdb-src}"
REF="${QDB_REF:-master}" # a commit sha pins the download; see tools/SOURCES.md
BASE="https://raw.githubusercontent.com/Questie/QuestieDB/$REF"
mkdir -p "$DEST"
fetch() {
  src="$1"
  out="$2"
  echo "get $out"
  curl -fsSL "$BASE/$src" -o "$DEST/$out"
}
fetch data/Forever/foreverQuestDB.lua foreverQuestDB.lua
fetch data/Forever/foreverNpcDB.lua foreverNpcDB.lua
fetch data/Forever/foreverObjectDB.lua foreverObjectDB.lua
fetch data/Forever/foreverItemDB.lua foreverItemDB.lua
fetch data/Forever/conversion.json conversion.json
fetch src/corrections/Forever/generated/foreverBaseQuest.lua foreverBaseQuest.lua
fetch src/corrections/Forever/generated/foreverBaseNpc.lua foreverBaseNpc.lua
fetch src/corrections/Forever/generated/foreverBaseObject.lua foreverBaseObject.lua
# Read by tools/refresh_forever.lua (tools/questie_forever.lua), not by build_questdb.lua:
fetch src/corrections/Forever/generated/foreverBaseItem.lua foreverBaseItem.lua
for t in Quest QuestRelation Npc Object Item; do
  fetch src/corrections/Forever/traces/forever${t}Traces.lua forever${t}Traces.lua
done
fetch src/corrections/Forever/foreverNPCFixes.lua foreverNPCFixes.lua
fetch src/corrections/Forever/foreverObjectFixes.lua foreverObjectFixes.lua
fetch src/corrections/Forever/foreverItemFixes.lua foreverItemFixes.lua
fetch src/corrections/Forever/foreverQuestFixes.lua foreverQuestFixes.lua
fetch src/corrections/enum/zones.lua zones.lua
fetch src/corrections/enum/expansions.lua expansions.lua
# Verify each file against the sha256 table in tools/SOURCES.md. The table
# belongs to one commit, so it is checked only when QDB_REF is that commit;
# any other ref (including master) is reported as unchecked.
PINNED=f6192072275b54a910ce0d50873fd17e0356e0aa
SOURCES="$(dirname "$0")/SOURCES.md"
if [ "$REF" = "$PINNED" ]; then
  SUMS="$DEST/.sha256"
  grep -E '^\| `[^`]+` \| `[0-9a-f]{64}` \|' "$SOURCES" |
    sed -E 's#^\| `([^`]*/)?([^`/]+)` \| `([0-9a-f]{64})` \|.*#\3  \2#' > "$SUMS"
  (cd "$DEST" && sha256sum -c .sha256) || { echo "sha256 mismatch against tools/SOURCES.md" >&2; exit 1; }
else
  echo "note: QDB_REF is not the commit pinned in tools/SOURCES.md; sha256 not checked"
fi
echo "ok $DEST"
