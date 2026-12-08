#!/usr/bin/env python3
"""Pull npc_vendor rows for quest objective items that have no loot table.

Writes compact DB/Vendors.lua (and tools/cache/vendors.lua) from a cMaNGOS
classic SQL dump. Used at build time; the addon never reads SQL.

Usage:
  python3 tools/extract_vendors.py \\
    --sql /tmp/serverdb/ClassicDB_1_12_1_z2815.sql.gz \\
    --maps tools/vendor/conversion.json \\
    --out DB/Vendors.lua
"""

from __future__ import annotations

import argparse
import os
import sys
from collections import defaultdict
from typing import Dict, List, Optional, Tuple

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from coords import cluster, load_transforms, world_to_pct  # noqa: E402
from extract_serverdb import i, iter_inserts, lua_escape, parse_sql_tuples  # noqa: E402
from spawns import SpawnReader  # noqa: E402

# Spawn tables (creature and its side tables) come from SpawnReader().tables,
# never from this set: id-0 spawns take their entry from those side tables.
WANTED = {
    "quest_template",
    "creature_template",
    "creature_loot_template",
    "gameobject_loot_template",
    "npc_vendor",
    "npc_vendor_template",
    "item_template",
}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--sql", required=True)
    ap.add_argument("--maps", default="tools/vendor/conversion.json")
    ap.add_argument("--out", default="DB/Vendors.lua")
    ap.add_argument("--cache", default="tools/cache/vendors.lua")
    args = ap.parse_args()

    transforms = load_transforms(args.maps)
    obj_items = set()
    drops = set()
    item_name: Dict[int, str] = {}
    item_buy: Dict[int, int] = {}
    npc_name: Dict[int, str] = {}
    npc_faction: Dict[int, int] = {}
    npc_template: Dict[int, int] = {}
    vendor_npcs: Dict[int, List[int]] = defaultdict(list)
    vendor_templates: Dict[int, List[int]] = defaultdict(list)
    # Creature spawns, id-0 rows included (tools/spawns.py).
    spawn_reader = SpawnReader(objects=False)

    for table, stmt in iter_inserts(args.sql, WANTED | spawn_reader.tables):
        vs = stmt.find("VALUES")
        if vs < 0:
            continue
        body = stmt[vs + 6 :]
        if table == "quest_template":
            for row in parse_sql_tuples(body):
                for k in range(4):
                    iid = i(row, 40 + k)
                    if iid:
                        obj_items.add(iid)
        elif table == "creature_loot_template" or table == "gameobject_loot_template":
            for row in parse_sql_tuples(body):
                item = i(row, 1)
                if item:
                    drops.add(item)
        elif table == "item_template":
            for row in parse_sql_tuples(body):
                eid = i(row, 0)
                if eid:
                    name = row[3] if len(row) > 3 and isinstance(row[3], str) else ""
                    item_name[eid] = name
                    item_buy[eid] = i(row, 8)
        elif table == "creature_template":
            for row in parse_sql_tuples(body):
                eid = i(row, 0)
                if not eid:
                    continue
                npc_name[eid] = row[1] if len(row) > 1 and isinstance(row[1], str) else ""
                npc_faction[eid] = i(row, 9)
                vtid = i(row, 76)
                if vtid:
                    npc_template[eid] = vtid
        elif table == "npc_vendor":
            for row in parse_sql_tuples(body):
                npc, item = i(row, 0), i(row, 1)
                if npc and item:
                    vendor_npcs[item].append(npc)
        elif table == "npc_vendor_template":
            for row in parse_sql_tuples(body):
                tid, item = i(row, 0), i(row, 1)
                if tid and item:
                    vendor_templates[item].append(tid)
        elif table in spawn_reader.tables:
            spawn_reader.feed(table, parse_sql_tuples(body))

    # Spawn rows -> entries, now that the side tables are read.
    problem = spawn_reader.resolve()
    if problem:
        print("ERROR:", problem, file=sys.stderr)
        return 2
    npc_raw = spawn_reader.npc_raw  # entry -> [(map, x, y)]

    # Template vendors: creature.VendorTemplateId -> npc_vendor_template.entry
    for item, tids in vendor_templates.items():
        tset = set(tids)
        for nid, tid in npc_template.items():
            if tid in tset:
                vendor_npcs[item].append(nid)

    vendor_only = sorted(iid for iid in obj_items if iid in vendor_npcs and iid not in drops)

    def convert(nid: int):
        pts = []
        for mmap, wx, wy in npc_raw.get(nid, []):
            got = world_to_pct(transforms, mmap, wx, wy)
            if got:
                pts.append(got)
        return cluster(pts)

    vendors = {}
    npc_spawns = {}
    for iid in vendor_only:
        recs = []
        seen = set()
        for nid in sorted(set(vendor_npcs[iid])):
            packed = convert(nid)
            if not packed:
                continue
            npc_spawns[nid] = {"name": npc_name.get(nid, ""), "spawns": packed}
            for ui, pts in packed:
                if not pts:
                    continue
                key = (nid, ui)
                if key in seen:
                    continue
                seen.add(key)
                recs.append(
                    {
                        "npc": nid,
                        "name": npc_name.get(nid, ""),
                        "map": ui,
                        "x": pts[0][0],
                        "y": pts[0][1],
                        "faction": npc_faction.get(nid, 0),
                    }
                )
        if recs:
            vendors[iid] = {
                "name": item_name.get(iid, ""),
                "buy": item_buy.get(iid, 0),
                "npcs": recs,
            }

    os.makedirs(os.path.dirname(args.out) or ".", exist_ok=True)
    header = (
        "-- Generated by tools/extract_vendors.py from cMaNGOS npc_vendor (GPL-3.0).\n"
        "-- Quest objective items with no creature/object loot. Do not edit by hand.\n"
        "local ns=TrueLevel\nns._QD=ns._QD or {}\nlocal n=nil\nlocal V={}\nns._QD.V=V\n"
    )
    lines = [header]
    for iid in sorted(vendors):
        e = vendors[iid]
        parts = []
        for r in e["npcs"]:
            parts.append(
                '{%d,"%s",%d,%.1f,%.1f,%d}'
                % (r["npc"], lua_escape(r["name"]), r["map"], r["x"], r["y"], r["faction"])
            )
        lines.append(
            'V[%d]={"%s",%d,{%s}}\n'
            % (iid, lua_escape(e["name"]), e["buy"], ",".join(parts))
        )
    with open(args.out, "w", encoding="utf-8") as out:
        out.writelines(lines)

    if args.cache:
        os.makedirs(os.path.dirname(args.cache) or ".", exist_ok=True)
        with open(args.cache, "w", encoding="utf-8") as out:
            out.write("-- Generated by tools/extract_vendors.py (GPL-3.0).\n")
            out.write("return {\nvendors={\n")
            for iid in sorted(vendors):
                e = vendors[iid]
                npcs = ",".join(
                    '{npc=%d,name="%s",map=%d,x=%.1f,y=%.1f,faction=%d}'
                    % (r["npc"], lua_escape(r["name"]), r["map"], r["x"], r["y"], r["faction"])
                    for r in e["npcs"]
                )
                out.write(
                    '[%d]={name="%s",buy=%d,npcs={%s}},\n'
                    % (iid, lua_escape(e["name"]), e["buy"], npcs)
                )
            out.write("},\n}\n")

    print(
        "wrote",
        args.out,
        "items",
        len(vendors),
        "npcs",
        len(npc_spawns),
        file=sys.stderr,
    )
    if 3713 in vendors:
        ther = [r for r in vendors[3713]["npcs"] if r["map"] == 1445]
        print("3713 Theramore", ther, file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
