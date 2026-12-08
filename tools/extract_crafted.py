#!/usr/bin/env python3
"""Quest objective items that are crafted (spell CREATE_ITEM), not looted or vendored.

Also extracts outdoor Auctioneer NPC spawns (NpcFlags & 0x1000).

Usage:
  python3 tools/extract_crafted.py \\
    --sql /tmp/serverdb/ClassicDB_1_12_1_z2815.sql.gz \\
    --maps tools/vendor/conversion.json \\
    --out DB/Crafted.lua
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
    "spell_template",
    "npc_trainer",
}

SPELL_EFFECT_CREATE_ITEM = 24
NPC_FLAG_AUCTIONEER = 0x1000  # 4096, cMaNGOS classic NpcFlags

SKILL_NAME = {
    129: "First Aid",
    164: "Blacksmithing",
    165: "Leatherworking",
    171: "Alchemy",
    182: "Herbalism",
    185: "Cooking",
    186: "Mining",
    197: "Tailoring",
    202: "Engineering",
    333: "Enchanting",
    356: "Fishing",
    393: "Skinning",
}

# RequiresSpellFocus -> profession name when npc_trainer has no reqskill.
FOCUS_SKILL = {
    1: "Blacksmithing",  # anvil
    2: "Tailoring",  # loom
    3: "Blacksmithing",  # forge
    4: "Cooking",
}


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--sql", required=True)
    ap.add_argument("--maps", default="tools/vendor/conversion.json")
    ap.add_argument("--out", default="DB/Crafted.lua")
    ap.add_argument("--cache", default="tools/cache/crafted.lua")
    args = ap.parse_args()

    transforms = load_transforms(args.maps)
    obj_items = set()
    drops = set()
    item_name: Dict[int, str] = {}
    vendor_items = set()
    vendor_templates: Dict[int, List[int]] = defaultdict(list)
    npc_template: Dict[int, int] = {}
    npc_name: Dict[int, str] = {}
    npc_faction: Dict[int, int] = {}
    npc_flags: Dict[int, int] = {}
    # Creature spawns, id-0 rows included (tools/spawns.py).
    spawn_reader = SpawnReader(objects=False)
    # item -> (spellId, spellName, focus)
    created: Dict[int, Tuple[int, str, int]] = {}
    # spell -> reqskill
    trainer_skill: Dict[int, int] = {}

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
        elif table == "creature_template":
            for row in parse_sql_tuples(body):
                eid = i(row, 0)
                if not eid:
                    continue
                npc_name[eid] = row[1] if len(row) > 1 and isinstance(row[1], str) else ""
                npc_faction[eid] = i(row, 9)
                npc_flags[eid] = i(row, 16)
                vtid = i(row, 76)
                if vtid:
                    npc_template[eid] = vtid
        elif table == "npc_vendor":
            for row in parse_sql_tuples(body):
                item = i(row, 1)
                if item:
                    vendor_items.add(item)
        elif table == "npc_vendor_template":
            for row in parse_sql_tuples(body):
                tid, item = i(row, 0), i(row, 1)
                if tid and item:
                    vendor_templates[item].append(tid)
        elif table in spawn_reader.tables:
            spawn_reader.feed(table, parse_sql_tuples(body))
        elif table == "spell_template":
            for row in parse_sql_tuples(body):
                sid = i(row, 0)
                if not sid:
                    continue
                focus = i(row, 15)
                sname = row[119] if len(row) > 119 and isinstance(row[119], str) else ""
                for slot in range(3):
                    effect = i(row, 61 + slot)
                    if effect != SPELL_EFFECT_CREATE_ITEM:
                        continue
                    iid = i(row, 103 + slot)
                    if iid and iid not in created:
                        created[iid] = (sid, sname, focus)
        elif table == "npc_trainer":
            for row in parse_sql_tuples(body):
                spell = i(row, 1)
                reqskill = i(row, 3)
                if spell and reqskill and spell not in trainer_skill:
                    trainer_skill[spell] = reqskill

    # Spawn rows -> entries, now that the side tables are read.
    problem = spawn_reader.resolve()
    if problem:
        print("ERROR:", problem, file=sys.stderr)
        return 2
    npc_raw = spawn_reader.npc_raw  # entry -> [(map, x, y)]

    for item, tids in vendor_templates.items():
        tset = set(tids)
        for nid, tid in npc_template.items():
            if tid in tset:
                vendor_items.add(item)
                break

    crafted_ids = sorted(
        iid
        for iid in obj_items
        if iid in created and iid not in drops and iid not in vendor_items
    )

    recipes = {}
    for iid in crafted_ids:
        sid, sname, focus = created[iid]
        skill_id = trainer_skill.get(sid, 0)
        skill = SKILL_NAME.get(skill_id) or FOCUS_SKILL.get(focus) or ""
        recipes[iid] = {
            "name": item_name.get(iid, "") or sname,
            "skill": skill,
            "spell": sid,
        }

    def convert(nid: int):
        pts = []
        for mmap, wx, wy in npc_raw.get(nid, []):
            got = world_to_pct(transforms, mmap, wx, wy)
            if got:
                pts.append(got)
        return cluster(pts)

    auctioneers = []
    seen_ah = set()
    for nid, flags in npc_flags.items():
        if (flags & NPC_FLAG_AUCTIONEER) == 0:
            continue
        packed = convert(nid)
        if not packed:
            continue
        name = npc_name.get(nid, "")
        fac = npc_faction.get(nid, 0)
        for ui, pts in packed:
            if not pts:
                continue
            key = (nid, ui)
            if key in seen_ah:
                continue
            seen_ah.add(key)
            auctioneers.append(
                {
                    "npc": nid,
                    "name": name,
                    "map": ui,
                    "x": pts[0][0],
                    "y": pts[0][1],
                    "faction": fac,
                }
            )
    auctioneers.sort(key=lambda r: (r["map"], r["npc"]))

    os.makedirs(os.path.dirname(args.out) or ".", exist_ok=True)
    header = (
        "-- Generated by tools/extract_crafted.py from cMaNGOS (GPL-3.0).\n"
        "-- Quest objItems with a CREATE_ITEM spell, no creature/object loot, not vendored.\n"
        "-- AH = outdoor Auctioneer spawns (NpcFlags 0x1000). Do not edit by hand.\n"
        "local ns=TrueLevel\nns._QD=ns._QD or {}\nlocal n=nil\n"
        "local R,AH={},{}\nns._QD.R=R\nns._QD.AH=AH\n"
    )
    lines = [header]
    for iid in sorted(recipes):
        e = recipes[iid]
        lines.append(
            'R[%d]={"%s","%s",%d}\n'
            % (iid, lua_escape(e["name"]), lua_escape(e["skill"]), e["spell"])
        )
    for r in auctioneers:
        lines.append(
            'AH[#AH+1]={%d,%.1f,%.1f,"%s",%d,%d}\n'
            % (r["map"], r["x"], r["y"], lua_escape(r["name"]), r["faction"], r["npc"])
        )
    with open(args.out, "w", encoding="utf-8") as out:
        out.writelines(lines)

    if args.cache:
        os.makedirs(os.path.dirname(args.cache) or ".", exist_ok=True)
        with open(args.cache, "w", encoding="utf-8") as out:
            out.write("-- Generated by tools/extract_crafted.py (GPL-3.0).\n")
            out.write("return {\nrecipes={\n")
            for iid in sorted(recipes):
                e = recipes[iid]
                out.write(
                    '[%d]={name="%s",skill="%s",spell=%d},\n'
                    % (iid, lua_escape(e["name"]), lua_escape(e["skill"]), e["spell"])
                )
            out.write("},\nauctioneers={\n")
            for r in auctioneers:
                out.write(
                    '{npc=%d,name="%s",map=%d,x=%.1f,y=%.1f,faction=%d},\n'
                    % (r["npc"], lua_escape(r["name"]), r["map"], r["x"], r["y"], r["faction"])
                )
            out.write("},\n}\n")

    print("wrote", args.out, "recipes", len(recipes), "auctioneers", len(auctioneers), file=sys.stderr)
    if 3853 in recipes:
        print("3853", recipes[3853], file=sys.stderr)
    else:
        print("3853 NOT in recipes; created=", created.get(3853), "drop", 3853 in drops, "vendor", 3853 in vendor_items, file=sys.stderr)
    no_source = sorted(
        iid
        for iid in obj_items
        if iid not in drops and iid not in vendor_items and iid not in created
    )
    print("objItems with no drop/vendor/craft", len(no_source), file=sys.stderr)
    for iid in no_source[:40]:
        print("  nosource", iid, item_name.get(iid, "?"), file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
