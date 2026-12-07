#!/bin/sh
# Download QuestieDB Forever inputs for tools/build_questdb.lua.
# Usage: tools/fetch_questdb.sh [dest]
set -e
DEST="${1:-/tmp/qdb-src}"
BASE="https://raw.githubusercontent.com/Questie/QuestieDB/master"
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
fetch src/corrections/Forever/foreverQuestFixes.lua foreverQuestFixes.lua
fetch src/corrections/enum/zones.lua zones.lua
fetch src/corrections/enum/expansions.lua expansions.lua
echo "ok $DEST"
