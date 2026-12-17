#!/usr/bin/env python3
"""What the cMaNGOS server dump knows about the entities DB/Spawns.lua has
no points for. Read-only on DB/; writes one Lua table that
tools/audit_zones.lua reads with --sources.

    python3 tools/nospawn_sources.py \\
      --sql <TrueLevel-data>/serverdb/ClassicDB_1_12_1_z2815.sql.gz \\
      --out tools/cache/nospawn_sources.lua

For every N[id] / O[id] row in DB/Spawns.lua with no points it records:
  maps    spawn rows per map id, every map (0 and 1 are the open world,
          anything else is an instance or battleground)
  pts     how many open-world spawns convert to a zone map (tools/coords.py),
          and one sample { uiMap, x, y }: a later fill is a pipeline run
  summon  how the server makes it appear when it has no spawn row: a spell
          that summons it, a dbscript that summons it, or an EventAI summon
  escort  the creature has a script_waypoint path (escort or walker)
  event   a spawn row tied to a game_event (holiday or world event)
"""

from __future__ import annotations

import argparse
import re
import sys
from collections import defaultdict
from typing import Dict, List

from coords import load_transforms, world_to_pct
from extract_serverdb import iter_inserts, parse_sql_tuples
from spawns import SpawnReader

# dbscripts command 10 TEMP_SUMMON_CREATURE (datalong = creature entry),
# 76 SUMMON_OBJECT (datalong = gameobject entry). All dbscripts_on_* tables
# share the column layout: id, delay, priority, command, datalong, ...
DBSCRIPT_TABLES = {
    "dbscripts_on_creature_death", "dbscripts_on_creature_movement", "dbscripts_on_event",
    "dbscripts_on_go_template_use", "dbscripts_on_go_use", "dbscripts_on_gossip",
    "dbscripts_on_quest_end", "dbscripts_on_quest_start", "dbscripts_on_relay",
    "dbscripts_on_spell",
}
SCRIPT_SUMMON_NPC, SCRIPT_SUMMON_OBJ = 10, 76
# creature_ai_scripts: three actions at columns 12, 16, 20 (type, p1, p2, p3).
# 12 ACTION_T_SUMMON and 32 ACTION_T_SUMMON_ID take the creature entry in p1.
EVENTAI_SUMMON = {12, 32}
# spell_template Effect1..3 (61..63), EffectMiscValue1..3 (106..108).
# Creature summons: 28 SUMMON, 41 SUMMON_WILD, 42 SUMMON_GUARDIAN,
# 73 SUMMON_POSSESSED, 97 SUMMON_CRITTER, 112 SUMMON_DEMON.
# Object summons: 50 TRANS_DOOR, 76 SUMMON_OBJECT_WILD, 104..107 SLOT1..4.
SPELL_NPC = {28, 41, 42, 73, 97, 112}
SPELL_OBJ = {50, 76, 104, 105, 106, 107}


def no_point_ids(spawns_lua: str) -> Dict[str, set]:
    """N/O ids whose DB/Spawns.lua row has no points: N[id]={"name",n}."""
    out = {"N": set(), "O": set()}
    pat = re.compile(r'^([NO])\[(\d+)\]=\{"(?:[^"\\]|\\.)*",n\}')
    with open(spawns_lua, encoding="utf-8") as f:
        for line in f:
            m = pat.match(line)
            if m:
                out[m.group(1)].add(int(m.group(2)))
    return out


def lua_str(s: str) -> str:
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def main(argv: List[str] = None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--sql", required=True)
    ap.add_argument("--maps", default="tools/vendor/conversion.json")
    ap.add_argument("--spawns", default="DB/Spawns.lua")
    ap.add_argument("--out", default="tools/cache/nospawn_sources.lua")
    args = ap.parse_args(argv)

    want = no_point_ids(args.spawns)
    transforms = load_transforms(args.maps)
    reader = SpawnReader()
    summon = {"N": defaultdict(set), "O": defaultdict(set)}
    escort = set()
    event_guids = set()
    tables = reader.tables | DBSCRIPT_TABLES | {
        "creature_ai_scripts", "spell_template", "script_waypoint", "game_event_creature"}
    for table, stmt in iter_inserts(args.sql, tables):
        vs = stmt.find("VALUES")
        if vs < 0:
            continue
        rows = parse_sql_tuples(stmt[vs + 6:])
        if table in reader.tables:
            reader.feed(table, rows)
        elif table in DBSCRIPT_TABLES:
            for r in rows:
                cmd, entry = int(r[3] or 0), int(r[4] or 0)
                if cmd == SCRIPT_SUMMON_NPC:
                    summon["N"][entry].add(table[len("dbscripts_on_"):])
                elif cmd == SCRIPT_SUMMON_OBJ:
                    summon["O"][entry].add(table[len("dbscripts_on_"):])
        elif table == "creature_ai_scripts":
            for r in rows:
                for c in (12, 16, 20):
                    if len(r) > c + 1 and int(r[c] or 0) in EVENTAI_SUMMON:
                        summon["N"][int(r[c + 1] or 0)].add("eventai")
        elif table == "spell_template":
            for r in rows:
                for e in range(3):
                    eff, misc = int(r[61 + e] or 0), int(r[106 + e] or 0)
                    if eff in SPELL_NPC:
                        summon["N"][misc].add("spell %d" % int(r[0]))
                    elif eff in SPELL_OBJ:
                        summon["O"][misc].add("spell %d" % int(r[0]))
        elif table == "script_waypoint":
            for r in rows:
                escort.add(int(r[0] or 0))
        elif table == "game_event_creature":
            for r in rows:
                event_guids.add(abs(int(r[0] or 0)))
    problem = reader.resolve()
    if problem:
        print("ERROR:", problem, file=sys.stderr)
        return 2
    event_entries = set()
    for guid, eid, _m, _x, _y in reader.rows["creature"]:
        if guid in event_guids:
            event_entries.update(reader.spawn_entry["creature"].get(guid, []))
            if eid:
                event_entries.add(eid)

    raw = {"N": reader.npc_raw, "O": reader.obj_raw}
    maps = {"N": reader.maps["creature"], "O": reader.maps["gameobject"]}
    lines = ["-- Generated by tools/nospawn_sources.py from the cMaNGOS dump. Read by",
             "-- tools/audit_zones.lua --sources. Only entities DB/Spawns.lua has no points for.",
             "return {"]
    counts = defaultdict(int)
    for kind in ("N", "O"):
        lines.append("  %s = {" % kind)
        for eid in sorted(want[kind]):
            parts = []
            m = maps[kind].get(eid)
            if m:
                parts.append("maps={%s}" % ",".join("[%d]=%d" % (k, v) for k, v in sorted(m.items())))
                counts[kind + " any spawn row"] += 1
            conv = [world_to_pct(transforms, mm, x, y) for mm, x, y in raw[kind].get(eid, [])]
            conv = [c for c in conv if c]
            if conv:
                parts.append("pts=%d,sample={%d,%.1f,%.1f}" % ((len(conv),) + conv[0]))
                counts[kind + " open-world points"] += 1
            if summon[kind].get(eid):
                parts.append("summon=%s" % lua_str(", ".join(sorted(summon[kind][eid])[:3])))
                counts[kind + " summoned"] += 1
            if kind == "N" and eid in escort:
                parts.append("escort=true")
            if kind == "N" and eid in event_entries:
                parts.append("event=true")
            if parts:
                lines.append("    [%d]={%s}," % (eid, ",".join(parts)))
        lines.append("  },")
    lines.append("}")
    with open(args.out, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("wrote", args.out, "no-point N", len(want["N"]), "O", len(want["O"]),
          dict(sorted(counts.items())), file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
