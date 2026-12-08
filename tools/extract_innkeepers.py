#!/usr/bin/env python3
"""Generate DB/InnkeepersGen.lua: innkeepers for the set-hearth reminder.

Reads a cMaNGOS classic SQL dump at build time (the addon never reads SQL)
and writes one row per inn bind name that DB/Inns.lua already lists in
ns.TravelDB.inns. The hand rows in ns.TravelDB.innkeepers stay
authoritative: the generated file only fills names they lack.

How a row is made:
  1. Innkeepers are creature_template rows with NpcFlags & 0x80
     (UNIT_NPC_FLAG_INNKEEPER in 1.12; 0x10000 is the TBC value). Checked
     against the dump: Innkeeper Farley has NpcFlags 135 = 0x87.
  2. Each spawn is converted to uiMapID percent coords (tools/coords.py).
  3. The side comes from the creature's faction template (FACTION_SIDE
     below). A template not in that table leaves the row out.
  4. The bind name is the DB/Inns.lua key in that zone. The client's
     GetBindLocation() reports that subzone name; the dump has no area
     names, so the key is matched by place: an inn name whose flight
     master (DB/FlightMasters.lua, same side or either side) stands
     within ANCHOR_PCT of the innkeeper wins; a zone with exactly one inn
     name and exactly one innkeeper takes it without an anchor. Anything
     else is left out and listed on stderr.

Idempotent: same dump in, same file out (rows sorted by name).

Usage:
  python tools/extract_innkeepers.py --sql <dump.sql.gz>
"""

from __future__ import annotations

import argparse
import math
import os
import re
import sys
from collections import defaultdict
from typing import Dict, List, Optional, Tuple

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from coords import load_transforms, world_to_pct  # noqa: E402
from extract_serverdb import i, iter_inserts, lua_escape, parse_sql_tuples  # noqa: E402
from spawns import SpawnReader  # noqa: E402

NPC_FLAG_INNKEEPER = 0x80  # 128, cMaNGOS classic NpcFlags

# Faction template -> "A" Alliance, "H" Horde, "N" both sides may bind.
# Only templates seen on innkeepers in the dump, each checked against the
# town the innkeeper stands in. Unknown templates leave the row out.
FACTION_SIDE: Dict[int, str] = {
    12: "A",  # Stormwind (Goldshire, Lakeshire, Darkshire, Southshore)
    55: "A",  # Ironforge (Kharanos, Thelsamar, Menethil)
    80: "A",  # Darnassus (Dolanaar, Auberdine, Astranaar, Nijel's Point)
    694: "A",  # Wildhammer Clan (Aerie Peak)
    894: "A",  # Theramore
    29: "H",  # Orgrimmar (Razor Hill, Crossroads, Grom'gol, Stonard)
    68: "H",  # Undercity (Brill, Tarren Mill, The Sepulcher)
    104: "H",  # Thunder Bluff (Bloodhoof, Freewind Post)
    126: "H",  # Darkspear Trolls
    1494: "H",  # Revantusk Trolls (Revantusk Village)
    69: "N",  # Ratchet
    120: "N",  # Booty Bay
    474: "N",  # Gadgetzan
    794: "N",  # Argent Dawn (Light's Hope Chapel)
    855: "N",  # Everlook
    994: "N",  # Cenarion Circle (Cenarion Hold)
}

# Percent distance on the zone map within which a flight master names
# the innkeeper's inn.
ANCHOR_PCT = 8.0

# An unanchored innkeeper must stand this far inside its map (pass 2).
EDGE_PCT = 15.0


def read_lua_inns(path: str) -> Dict[str, int]:
    """ns.TravelDB.inns from DB/Inns.lua: bind name -> zone uiMapID."""
    text = open(path, encoding="utf-8").read()
    start = text.index("ns.TravelDB.inns = {")
    end = text.index("}", start)
    out = {}
    for name, ui in re.findall(r'\["([^"]+)"\]\s*=\s*(\d+)', text[start:end]):
        out[name.replace("\\'", "'")] = int(ui)
    return out


def read_lua_hand_keepers(path: str) -> Dict[str, str]:
    """ns.TravelDB.innkeepers hand rows: bind name -> npc name."""
    text = open(path, encoding="utf-8").read()
    start = text.index("ns.TravelDB.innkeepers = {")
    end = text.index("\n}", start)
    return dict(re.findall(r'\["([^"]+)"\]\s*=\s*\{\s*"([^"]+)"', text[start:end]))


def read_flight_masters(path: str) -> List[Tuple[str, str, int, float, float]]:
    text = open(path, encoding="utf-8").read()
    rows = re.findall(r'\{\s*"([^"]+)",\s*"([AH])",\s*(\d+),\s*([\d.]+),\s*([\d.]+)\s*\}', text)
    return [(n, s, int(u), float(x), float(y)) for n, s, u, x, y in rows]


def anchor_name(inn: str, fm: str) -> bool:
    """Does flight master node `fm` name inn `inn`? ("Theramore" names
    "Theramore Isle", "Crossroads" names "The Crossroads")."""
    a = inn.lower().replace("the ", "")
    b = fm.lower().replace("the ", "")
    return a.startswith(b) or b.startswith(a)


def all_maps(transforms, mmap: int, wx: float, wy: float) -> List[Tuple[int, float, float]]:
    """Every (uiMapID, x, y) whose texture holds this world point, not
    only the smallest one coords.world_to_pct keeps."""
    out = []
    for t in transforms:
        if t.get("map_id") is not None and int(t["map_id"]) == int(mmap):
            got = world_to_pct([t], mmap, wx, wy)
            if got and got not in out:
                out.append(got)
    return out


def offer(chosen, left_out, name, rec, npc_name) -> None:
    """Keep the closest-anchored spawn per inn name; list the loser."""
    old = chosen.get(name)
    if old and old[1] == rec[1]:
        if rec[0] < old[0]:
            chosen[name] = rec
        return
    if old and (old[0], old[1]) <= (rec[0], rec[1]):
        left_out.append("%s (%d): %s already has %s" % (npc_name[rec[1]], rec[1], name, npc_name[old[1]]))
        return
    if old:
        left_out.append("%s (%d): %s went to %s" % (npc_name[old[1]], old[1], name, npc_name[rec[1]]))
    chosen[name] = rec


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--sql", required=True)
    ap.add_argument("--maps", default="tools/vendor/conversion.json")
    ap.add_argument("--inns", default="DB/Inns.lua")
    ap.add_argument("--flights", default="DB/FlightMasters.lua")
    ap.add_argument("--out", default="DB/InnkeepersGen.lua")
    ap.add_argument("--list", action="store_true", help="print every innkeeper spawn and exit")
    args = ap.parse_args()

    transforms = load_transforms(args.maps)
    inns = read_lua_inns(args.inns)
    hand = read_lua_hand_keepers(args.inns)
    fms = read_flight_masters(args.flights)

    npc_name: Dict[int, str] = {}
    npc_faction: Dict[int, int] = {}
    keepers = set()
    spawn_reader = SpawnReader(objects=False)
    for table, stmt in iter_inserts(args.sql, {"creature_template"} | spawn_reader.tables):
        vs = stmt.find("VALUES")
        if vs < 0:
            continue
        body = stmt[vs + 6 :]
        if table == "creature_template":
            for row in parse_sql_tuples(body):
                eid = i(row, 0)
                if eid and (i(row, 16) & NPC_FLAG_INNKEEPER):
                    keepers.add(eid)
                    npc_name[eid] = row[1] if isinstance(row[1], str) else ""
                    npc_faction[eid] = i(row, 9)
        else:
            spawn_reader.feed(table, parse_sql_tuples(body))
    problem = spawn_reader.resolve()
    if problem:
        print("ERROR:", problem, file=sys.stderr)
        return 2

    # (entry, uiMapID, x, y, world map, world x, world y), one per spawn.
    spots: List[Tuple[int, int, float, float, int, float, float]] = []
    for eid in sorted(keepers):
        for mmap, wx, wy in spawn_reader.npc_raw.get(eid, []):
            got = world_to_pct(transforms, mmap, wx, wy)
            if got:
                spots.append((eid, got[0], got[1], got[2], mmap, wx, wy))

    if args.list:
        for eid, ui, x, y, _, _, _ in spots:
            print(eid, ui, x, y, npc_faction[eid], npc_name[eid], sep="\t")
        return 0

    # Pass 1, anchored: a flight master of the inn's name within reach.
    # coords.py keeps only the smallest map that contains a spawn, and
    # some zone textures overlap (the Crossroads lands on the Durotar
    # map), so every map that holds the spawn is tried here.
    chosen: Dict[str, Tuple[float, int, int, float, float]] = {}
    left_out: List[str] = []
    anchored = set()
    for k, (eid, ui, x, y, wm, wx, wy) in enumerate(spots):
        best: Optional[Tuple[float, str, int, float, float]] = None
        for mui, mx, my in all_maps(transforms, wm, wx, wy):
            for n in sorted(nm for nm, z in inns.items() if z == mui):
                for fname, _, fui, fx, fy in fms:
                    if fui == mui and anchor_name(n, fname):
                        d = math.hypot(fx - mx, fy - my)
                        if d <= ANCHOR_PCT and (best is None or d < best[0]):
                            best = (d, n, mui, mx, my)
        if best:
            anchored.add(k)
            offer(chosen, left_out, best[1], (best[0], eid, best[2], best[3], best[4]), npc_name)

    # Pass 2, unanchored: a zone with one inn name and exactly one
    # "Innkeeper ..." spawn left over (mount vendors also carry the flag),
    # and that spawn sits at least EDGE_PCT inside its map. A spawn that
    # coords.py misplaced onto a smaller neighbour lands near that map's
    # edge (Camp Taurajo at 9.8 on Dustwallow, the Crossroads at 12.9 on
    # Durotar), so the edge rule keeps the overlap bug out.
    loose = defaultdict(list)
    for k, (eid, ui, x, y, _, _, _) in enumerate(spots):
        if k not in anchored and npc_name[eid].startswith("Innkeeper "):
            loose[ui].append(k)
    for k, (eid, ui, x, y, wm, wx, wy) in enumerate(spots):
        if k in anchored:
            continue
        label = "%s (%d) at %d %.1f,%.1f" % (npc_name[eid], eid, ui, x, y)
        names = sorted(n for n, z in inns.items() if z == ui)
        maps = all_maps(transforms, wm, wx, wy)
        interior = min(x, y, 100.0 - x, 100.0 - y) >= EDGE_PCT
        if len(names) == 1 and loose[ui] == [k] and interior and names[0] not in chosen:
            offer(chosen, left_out, names[0], (99.0, eid, ui, x, y), npc_name)
        else:
            left_out.append(label + ": no inn name in reach (maps %s)"
                            % ",".join(str(m[0]) for m in maps))

    # Side last, so an unknown template is listed against a named inn.
    for name in sorted(chosen):
        eid = chosen[name][1]
        if npc_faction[eid] not in FACTION_SIDE:
            left_out.append("%s (%d) for %s: faction template %d unknown"
                            % (npc_name[eid], eid, name, npc_faction[eid]))
            del chosen[name]

    lines = [
        "-- Generated by tools/extract_innkeepers.py from cMaNGOS creature data (GPL-3.0).\n",
        "-- Innkeepers for the set-hearth reminder, keyed by DB/Inns.lua bind name:\n",
        "-- { npc, x, y, side } (side \"A\", \"H\" or \"N\"). Hand rows in DB/Inns.lua win.\n",
        "-- Do not edit by hand. See tools/SOURCES.md.\n",
        "local ns = TrueLevel\n",
        "ns.TravelDB = ns.TravelDB or {}\n",
        "local K = ns.TravelDB.innkeepers or {}\n",
        "ns.TravelDB.innkeepers = K\n",
    ]
    added = 0
    for name in sorted(chosen):
        _, eid, ui, x, y = chosen[name]
        npc, side = npc_name[eid], FACTION_SIDE[npc_faction[eid]]
        if name in hand:
            continue
        lines.append(
            'K["%s"] = K["%s"] or { "%s", %.1f, %.1f, "%s" }\n'
            % (lua_escape(name), lua_escape(name), lua_escape(npc), x, y, side)
        )
        added += 1
    # CRLF on every platform, like the other DB/*.lua files.
    with open(args.out, "w", encoding="utf-8", newline="\r\n") as out:
        out.writelines(lines)

    print("innkeepers: %d generated rows, %d hand rows kept, %d spawns left out"
          % (added, len(hand), len(left_out)), file=sys.stderr)
    for line in sorted(set(left_out)):
        print("  left out:", line, file=sys.stderr)
    missing = sorted(n for n in inns if n not in chosen and n not in hand)
    for n in missing:
        print("  inn with no innkeeper:", n, file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
