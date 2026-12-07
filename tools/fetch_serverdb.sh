#!/bin/sh
# Download the cMaNGOS classic world SQL dump used by extract_serverdb.py.
# Usage: tools/fetch_serverdb.sh [dest]
#
# Primary source: cmangos/classic-db Full_DB (GPL-3.0). Pin CLASSICDB_FILE
# if upstream renames the archive. VMaNGOS database was not used: the
# public dump was not reachable from this environment; see tools/SOURCES.md.
set -e
DEST="${1:-/tmp/serverdb}"
FILE="${CLASSICDB_FILE:-ClassicDB_1_12_1_z2815.sql.gz}"
BASE="${CLASSICDB_BASE:-https://raw.githubusercontent.com/cmangos/classic-db/master/Full_DB}"
mkdir -p "$DEST"
echo "get $FILE"
curl -fsSL "$BASE/$FILE" -o "$DEST/$FILE"
echo "ok $DEST/$FILE"
echo "next: python3 tools/extract_serverdb.py --sql $DEST/$FILE --maps tools/vendor/conversion.json --out tools/cache/server.lua"
