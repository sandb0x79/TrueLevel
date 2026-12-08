#!/usr/bin/env python3
"""Extract a compact quest DB from a cMaNGOS/VMaNGOS classic world SQL dump.

Reads ClassicDB_*.sql.gz (GPL-3.0, cmangos/classic-db), converts creature /
gameobject world coordinates to Forever uiMapID percents via tools/coords.py
and tools/vendor/conversion.json, and writes tools/cache/server.lua.

Usage:
  python3 tools/extract_serverdb.py \\
    --sql /tmp/serverdb/ClassicDB_1_12_1_z2815.sql.gz \\
    --maps tools/vendor/conversion.json \\
    --out tools/cache/server.lua

  python3 tools/extract_serverdb.py --selfcheck

The extractor exits non-zero when more than MAX_UNRESOLVED_LOOT of the
gameobject or creature loot rows name a loot template that no
gameobject_template data1 or creature_template LootId uses (see
check_loot_resolution). It also exits non-zero when more than
MAX_UNRESOLVED_SPAWNS of the creature or gameobject spawn rows with id 0
find no entry in *_spawn_entry or spawn_group_entry (check_spawn_resolution).
--selfcheck runs the pipeline on a tiny built-in dump and proves both
guards trip.
"""

from __future__ import annotations

import argparse
import gzip
import os
import sys
import tempfile
from collections import defaultdict
from typing import Any, Dict, Iterable, List, Optional, Tuple

# Allow `python3 tools/extract_serverdb.py` from repo root.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from coords import cluster, load_transforms, world_to_pct  # noqa: E402

WANTED = {
    "quest_template",
    "creature",
    "creature_template",
    "creature_questrelation",
    "creature_involvedrelation",
    "gameobject",
    "gameobject_template",
    "gameobject_questrelation",
    "gameobject_involvedrelation",
    "creature_loot_template",
    "gameobject_loot_template",
    "item_loot_template",
    "creature_spawn_entry",
    "gameobject_spawn_entry",
    "spawn_group",
    "spawn_group_entry",
    "spawn_group_spawn",
}

# Largest share of creature / gameobject spawn rows with id 0 that no side
# table gives an entry. cMaNGOS writes id 0 for a spawn that picks its
# entry at load time from creature_spawn_entry / gameobject_spawn_entry
# (guid, entry) or from its spawn group's spawn_group_entry list. Before
# this fix those rows were dropped, so 2802 creature spawns (Shadowmaw
# Panther 684: all 77) and 3614 gameobject spawns were lost. ClassicDB
# z2815 (2026-12-08): 2 of 2802 creature and 0 of 3614 gameobject id-0
# rows resolve to nothing. Reading the side tables with swapped columns,
# or not reading them, leaves 100% unresolved; 2% still trips on that.
MAX_UNRESOLVED_SPAWNS = 0.02

# spawn_group.Type: 0 creature group, 1 gameobject group.
SPAWN_GROUP_TYPE = {"creature": 0, "gameobject": 1}

# Largest share of loot rows allowed to name a loot id that no template
# uses. Applies to gameobject_loot_template (resolved through
# gameobject_template data1) and creature_loot_template (resolved through
# creature_template LootId). ClassicDB z2815 (2026-12-08): 0 of 12472
# gameobject rows and 0 of 150884 creature rows unresolved (reference rows
# excluded; 12548 gameobject rows with them). Reading data1 from the
# wrong column (index 8) gave 12473 of 12548 (99.4%), and reading the loot
# table before the templates without the deferred resolve gave 100%. 2%
# leaves room for a few orphan templates in another dump release and still
# trips on either bug.
MAX_UNRESOLVED_LOOT = 0.02

# creature_template column of LootId (Entry=0, Name=1, ... LootId=56 in the
# ClassicDB z2815 CREATE TABLE). A creature's loot table is its LootId, not
# its entry: Plague Slime (Blue), (Red) and (Green), 16783-16785, all use
# LootId 16243, which is Plague Slime's entry. In z2815 those are the only
# 3 of 10384 creatures whose nonzero LootId differs from the entry.
CREATURE_LOOT_ID_COL = 56

# Gameobject types whose data1 is a loot template id: 3 chest (also herb
# and ore nodes) and 25 fishing hole. Type 2 (questgiver) was listed here
# before 0.17.15, but its data1 is a quest list, so Corrupted Songflower
# and Beached Sea Turtle were linked to The Book of Ur and Burning Blade
# Stash loot. Type 57 does not exist in classic.
LOOT_GO_TYPES = (3, 25)

# Forever-verified guide points (Human 1-10). Used as a conversion sanity check.
KNOWN = {
    197: (1429, 48.8, 41.6, "Marshal McBride"),
    823: (1429, 48.2, 42.8, "Deputy Willem"),
}


def parse_sql_tuples(body: str) -> Iterable[List[Any]]:
    """Yield rows from the VALUES (...) , (...) portion of an INSERT."""
    i = 0
    n = len(body)
    while i < n:
        while i < n and body[i] in " \t\r\n,;":
            i += 1
        if i >= n:
            break
        if body[i] != "(":
            i += 1
            continue
        i += 1
        row: List[Any] = []
        while i < n:
            while i < n and body[i] in " \t\r\n":
                i += 1
            if i >= n:
                break
            if body[i] == ")":
                i += 1
                yield row
                break
            if body[i] == "'":
                i += 1
                buf: List[str] = []
                while i < n:
                    ch = body[i]
                    if ch == "\\" and i + 1 < n:
                        buf.append(body[i + 1])
                        i += 2
                        continue
                    if ch == "'":
                        if i + 1 < n and body[i + 1] == "'":
                            buf.append("'")
                            i += 2
                            continue
                        i += 1
                        break
                    buf.append(ch)
                    i += 1
                row.append("".join(buf))
            elif body.startswith("NULL", i) or body.startswith("null", i):
                row.append(None)
                i += 4
            else:
                j = i
                while i < n and body[i] not in ",)":
                    i += 1
                tok = body[j:i].strip()
                if tok == "":
                    row.append(None)
                elif "." in tok or "e" in tok or "E" in tok:
                    try:
                        row.append(float(tok))
                    except ValueError:
                        row.append(tok)
                else:
                    try:
                        row.append(int(tok))
                    except ValueError:
                        row.append(tok)
            while i < n and body[i] in " \t":
                i += 1
            if i < n and body[i] == ",":
                i += 1


def iter_inserts(path: str, tables: set) -> Iterable[Tuple[str, str]]:
    opener = gzip.open if path.endswith(".gz") else open
    with opener(path, "rt", encoding="utf-8", errors="replace") as f:
        buf = ""
        current = None
        for line in f:
            if current is None:
                if not line.startswith("INSERT INTO `"):
                    continue
                tick = line.find("`", 13)
                if tick < 0:
                    continue
                name = line[13:tick]
                if name not in tables:
                    continue
                current = name
                buf = line
                if ";" in line:
                    # may be inside a string; parser still handles leftover
                    yield name, buf
                    current = None
                    buf = ""
            else:
                buf += line
                # crude end: line ends with ); after a VALUES batch
                stripped = line.rstrip()
                if stripped.endswith(";") and stripped.count("'") % 2 == 0:
                    yield current, buf
                    current = None
                    buf = ""


def lua_escape(s: str) -> str:
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", " ").replace("\r", "")


def lua_list(xs: Optional[List[int]]) -> str:
    if not xs:
        return "n"
    return "{" + ",".join(str(int(x)) for x in xs) + "}"


def lua_spawns(packed) -> str:
    if not packed:
        return "n"
    parts = []
    for ui, pts in packed:
        inner = ",".join("{%.1f,%.1f}" % (p[0], p[1]) for p in pts)
        parts.append("{%d,{%s}}" % (ui, inner))
    return "{" + ",".join(parts) + "}"


def i(row, idx, default=0):
    if idx >= len(row) or row[idx] is None:
        return default
    try:
        return int(row[idx])
    except (TypeError, ValueError):
        return default


def check_loot_resolution(kind: str, total: int, unresolved: int, n_loot_ids: int) -> Optional[str]:
    """Return an error message when loot resolution looks broken, else None.
    kind names the loot table ("gameobject" or "creature") in the message."""
    if total and not n_loot_ids:
        return ("%s loot rows were read but no %s_template row gave a loot id: "
                "check the loot id column and table order" % (kind, kind))
    if total and unresolved > total * MAX_UNRESOLVED_LOOT:
        return ("%d of %d %s loot rows (%.1f%%) name no template's loot id, "
                "over the %.0f%% bound: check the loot id column and table order"
                % (unresolved, total, kind, 100.0 * unresolved / total, 100 * MAX_UNRESOLVED_LOOT))
    return None


def resolve_loot(kind: str, rows: List[tuple], loot_to_ids: Dict[int, List[int]],
                 drops: Dict[int, List[int]]) -> Optional[str]:
    """Add each (loot id, item) row to drops[item] as the ids that use that
    loot id. A loot id no template names is counted and dropped, never kept
    as an entity id. Returns an error message from check_loot_resolution."""
    unresolved = 0
    for loot_id, item in rows:
        ids = loot_to_ids.get(loot_id)
        if not ids:
            unresolved += 1
            continue
        drops[item].extend(ids)
    print(kind, "loot rows", len(rows), "unresolved", unresolved, file=sys.stderr)
    return check_loot_resolution(kind, len(rows), unresolved, len(loot_to_ids))


def check_spawn_resolution(kind: str, total: int, unresolved: int) -> Optional[str]:
    """Return an error message when too many id-0 spawn rows found no entry."""
    if total and unresolved > total * MAX_UNRESOLVED_SPAWNS:
        return ("%d of %d %s spawn rows with id 0 (%.1f%%) have no entry in %s_spawn_entry "
                "or spawn_group_entry, over the %.0f%% bound: check the side table columns"
                % (unresolved, total, kind, 100.0 * unresolved / total, kind,
                   100 * MAX_UNRESOLVED_SPAWNS))
    return None


def resolve_spawns(kind: str, rows: List[tuple], spawn_entry: Dict[int, List[int]],
                   group_type: Dict[int, int], group_entries: Dict[int, List[int]],
                   group_of_guid: Dict[int, List[int]],
                   raw: Dict[int, List[Tuple[int, float, float]]]) -> Optional[str]:
    """Add each (guid, id, map, x, y) spawn row to raw[entry] for every entry
    the spawn can be: its id when nonzero, every entry the *_spawn_entry
    table lists for its guid, and, when the id is 0, every entry of each
    spawn group of this kind that holds the guid. Only maps 0 and 1 are
    kept. Returns an error message from check_spawn_resolution."""
    want_type = SPAWN_GROUP_TYPE[kind]
    zero = unresolved = 0
    for guid, eid, mmap, wx, wy in rows:
        entries = set(spawn_entry.get(guid, []))
        if eid:
            entries.add(eid)
        else:
            zero += 1
            for gid in group_of_guid.get(guid, []):
                if group_type.get(gid) == want_type:
                    entries.update(group_entries.get(gid, []))
            if not entries:
                unresolved += 1
        if mmap in (0, 1):
            for e in sorted(entries):
                raw[e].append((mmap, wx, wy))
    print(kind, "spawn rows", len(rows), "id 0", zero, "unresolved", unresolved, file=sys.stderr)
    return check_spawn_resolution(kind, zero, unresolved)


def main(argv: Optional[List[str]] = None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--sql")
    ap.add_argument("--maps", default="tools/vendor/conversion.json")
    ap.add_argument("--out", default="tools/cache/server.lua")
    ap.add_argument("--selfcheck", action="store_true",
                    help="run on a built-in fixture dump and exit")
    args = ap.parse_args(argv)
    if args.selfcheck:
        return selfcheck(args.maps)
    if not args.sql:
        ap.error("--sql is required")

    transforms = load_transforms(args.maps)
    print("transforms", len(transforms), file=sys.stderr)

    quests: Dict[int, dict] = {}
    npc_name: Dict[int, str] = {}
    obj_name: Dict[int, str] = {}
    obj_loot_id: Dict[int, int] = {}
    npc_raw: Dict[int, List[Tuple[int, float, float]]] = defaultdict(list)
    obj_raw: Dict[int, List[Tuple[int, float, float]]] = defaultdict(list)
    start_npc: Dict[int, List[int]] = defaultdict(list)
    end_npc: Dict[int, List[int]] = defaultdict(list)
    start_obj: Dict[int, List[int]] = defaultdict(list)
    end_obj: Dict[int, List[int]] = defaultdict(list)
    npc_drops: Dict[int, List[int]] = defaultdict(list)  # item -> npcs
    obj_drops: Dict[int, List[int]] = defaultdict(list)
    go_loot_to_obj: Dict[int, List[int]] = defaultdict(list)
    go_loot_rows: List[tuple] = []  # (loot entry, item), resolved after the pass
    npc_loot_to_npc: Dict[int, List[int]] = defaultdict(list)
    npc_loot_rows: List[tuple] = []  # (loot entry, item), resolved after the pass
    # Spawn rows (guid, id, map, x, y), resolved after the pass because the
    # side tables that name the entry of an id-0 spawn come later.
    npc_spawn_rows: List[tuple] = []
    obj_spawn_rows: List[tuple] = []
    npc_spawn_entry: Dict[int, List[int]] = defaultdict(list)  # guid -> entries
    obj_spawn_entry: Dict[int, List[int]] = defaultdict(list)
    group_type: Dict[int, int] = {}  # spawn group id -> Type
    group_entries: Dict[int, List[int]] = defaultdict(list)  # group -> entries
    group_of_guid: Dict[int, List[int]] = defaultdict(list)  # guid -> groups

    n_inserts = 0
    for table, stmt in iter_inserts(args.sql, WANTED):
        n_inserts += 1
        vs = stmt.find("VALUES")
        if vs < 0:
            continue
        body = stmt[vs + 6:]
        if table == "quest_template":
            for row in parse_sql_tuples(body):
                qid = i(row, 0)
                if qid <= 0:
                    continue
                title = row[30] if len(row) > 30 and isinstance(row[30], str) else ""
                if not title:
                    continue
                zone = i(row, 2)
                qtype = i(row, 6)
                flags = i(row, 20)
                special = i(row, 21)
                prev_q = i(row, 22)
                excl_g = i(row, 24)
                next_chain = i(row, 26)
                src_item = i(row, 27)
                items, cres, gos = [], [], []
                for k in range(4):
                    iid = i(row, 40 + k)
                    if iid:
                        items.append(iid)
                    cg = i(row, 56 + k)
                    if cg > 0:
                        cres.append(cg)
                    elif cg < 0:
                        gos.append(-cg)
                dungeon = qtype in (62, 81, 88, 89) or (flags & 64) == 64
                repeatable = (special & 1) == 1
                pre_s = [prev_q] if prev_q > 0 else ([] if prev_q == 0 else [abs(prev_q)])
                quests[qid] = {
                    "name": title,
                    "qlevel": i(row, 5),
                    "minlevel": i(row, 3),
                    "races": i(row, 8),
                    "classes": i(row, 7),
                    "zone": zone if zone > 0 else 0,
                    "next": next_chain,
                    "dungeon": dungeon,
                    "repeatable": repeatable,
                    "si": [src_item] if src_item else [],
                    "oi": items,
                    "oc": cres,
                    "oo": gos,
                    "preS": pre_s,
                    "exclGroup": excl_g,
                }
        elif table == "creature_template":
            for row in parse_sql_tuples(body):
                eid = i(row, 0)
                name = row[1] if len(row) > 1 and isinstance(row[1], str) else ""
                if eid and name:
                    npc_name[eid] = name
                loot_id = i(row, CREATURE_LOOT_ID_COL)
                if eid and loot_id > 0:
                    npc_loot_to_npc[loot_id].append(eid)
        elif table == "gameobject_template":
            for row in parse_sql_tuples(body):
                eid = i(row, 0)
                name = row[3] if len(row) > 3 and isinstance(row[3], str) else ""
                if eid:
                    obj_name[eid] = name or ""
                    # chests / gather nodes: data1 is loot template.
                    # ClassicDB columns: entry, type, displayId, name,
                    # faction, flags, ExtraFlags, size, data0, data1, ...
                    # so data1 is index 9 (ExtraFlags sits before size).
                    gtype = i(row, 1)
                    data1 = i(row, 9)
                    if gtype in LOOT_GO_TYPES and data1 > 0:
                        obj_loot_id[eid] = data1
                        go_loot_to_obj[data1].append(eid)
        elif table in ("creature", "gameobject"):
            # Columns: guid, id, map, spawnMask, position_x, position_y.
            # id 0 means the entry comes from a side table (see
            # MAX_UNRESOLVED_SPAWNS); those tables sort after this one, so
            # every row is kept and resolved after the pass.
            dest = npc_spawn_rows if table == "creature" else obj_spawn_rows
            for row in parse_sql_tuples(body):
                dest.append((i(row, 0), i(row, 1), i(row, 2),
                             float(row[4] or 0), float(row[5] or 0)))
        elif table in ("creature_spawn_entry", "gameobject_spawn_entry"):
            # Columns: guid, entry. One row per entry the spawn may be.
            dest_map = npc_spawn_entry if table == "creature_spawn_entry" else obj_spawn_entry
            for row in parse_sql_tuples(body):
                guid, entry = i(row, 0), i(row, 1)
                if guid and entry:
                    dest_map[guid].append(entry)
        elif table == "spawn_group":
            # Columns: Id, Name, Type, ...
            for row in parse_sql_tuples(body):
                group_type[i(row, 0)] = i(row, 2)
        elif table == "spawn_group_entry":
            # Columns: Id, Entry, MinCount, MaxCount, Chance.
            for row in parse_sql_tuples(body):
                if i(row, 1):
                    group_entries[i(row, 0)].append(i(row, 1))
        elif table == "spawn_group_spawn":
            # Columns: Id, Guid, SlotId, Chance.
            for row in parse_sql_tuples(body):
                group_of_guid[i(row, 1)].append(i(row, 0))
        elif table == "creature_questrelation":
            for row in parse_sql_tuples(body):
                start_npc[i(row, 1)].append(i(row, 0))
        elif table == "creature_involvedrelation":
            for row in parse_sql_tuples(body):
                end_npc[i(row, 1)].append(i(row, 0))
        elif table == "gameobject_questrelation":
            for row in parse_sql_tuples(body):
                start_obj[i(row, 1)].append(i(row, 0))
        elif table == "gameobject_involvedrelation":
            for row in parse_sql_tuples(body):
                end_obj[i(row, 1)].append(i(row, 0))
        elif table == "creature_loot_template":
            for row in parse_sql_tuples(body):
                entry, item = i(row, 0), i(row, 1)
                # Negative chance = quest-required drop; still a source.
                # Negative mincountOrRef (column 4) makes the row a
                # reference_loot_template pointer, so its item column is
                # not an item; those rows are skipped (see SOURCES.md).
                # The entry is a LootId, not a creature id, and
                # creature_template comes after this table in the dump, so
                # resolve after the pass like the gameobject rows below.
                if entry and item and i(row, 4) >= 0:
                    npc_loot_rows.append((entry, item))
        elif table == "gameobject_loot_template":
            for row in parse_sql_tuples(body):
                entry, item = i(row, 0), i(row, 1)
                if entry and item and i(row, 4) >= 0:
                    # The entry is a loot template id (gameobject_template
                    # data1), not a gameobject id. The dump is alphabetical,
                    # so gameobject_loot_template is read BEFORE
                    # gameobject_template and go_loot_to_obj is still empty
                    # here. The old `go_loot_to_obj.get(entry, [entry])`
                    # therefore wrote the loot id as the object id for every
                    # row (Kurzen's Mystery tablets -> Silverpine signposts
                    # 1689-1692). Resolve after the pass; never fall back.
                    go_loot_rows.append((entry, item))
        elif table == "item_loot_template":
            for row in parse_sql_tuples(body):
                # containers: skip expanding for compactness
                pass

    # Loot template id -> gameobject / creature ids, now that every template
    # is read. An entry no template names is dropped, never kept as an id.
    for kind, rows, lookup, drops in (
        ("gameobject", go_loot_rows, go_loot_to_obj, obj_drops),
        ("creature", npc_loot_rows, npc_loot_to_npc, npc_drops),
    ):
        problem = resolve_loot(kind, rows, lookup, drops)
        if problem:
            print("ERROR:", problem, file=sys.stderr)
            return 2

    # Spawn rows -> entries, now that the side tables are read. A creature
    # guid and a gameobject guid can share a number, so each kind only
    # looks at its own *_spawn_entry table and its own group type.
    for kind, rows, spawn_entry, raw in (
        ("creature", npc_spawn_rows, npc_spawn_entry, npc_raw),
        ("gameobject", obj_spawn_rows, obj_spawn_entry, obj_raw),
    ):
        problem = resolve_spawns(kind, rows, spawn_entry, group_type, group_entries,
                                 group_of_guid, raw)
        if problem:
            print("ERROR:", problem, file=sys.stderr)
            return 2

    print("parsed inserts", n_inserts, "quests", len(quests), "npc templates", len(npc_name), file=sys.stderr)

    # Exclusive groups: positive = pick one; we store the siblings.
    by_group: Dict[int, List[int]] = defaultdict(list)
    for qid, q in quests.items():
        g = q.get("exclGroup") or 0
        if g > 0:
            by_group[g].append(qid)
    for qid, q in quests.items():
        g = q.get("exclGroup") or 0
        if g > 0:
            q["excl"] = [x for x in by_group[g] if x != qid]
        else:
            q["excl"] = []
        q["sn"] = start_npc.get(qid, [])
        q["en"] = end_npc.get(qid, [])
        q["so"] = start_obj.get(qid, [])
        q["eo"] = end_obj.get(qid, [])

    # Only keep entities the planner actually looks up.
    needed_npc = set()
    needed_obj = set()
    needed_item = set()
    for q in quests.values():
        needed_npc.update(q["sn"])
        needed_npc.update(q["en"])
        needed_npc.update(q["oc"])
        needed_obj.update(q["so"])
        needed_obj.update(q["eo"])
        needed_obj.update(q["oo"])
        needed_item.update(q["oi"])
        needed_item.update(q["si"])
    for item in list(needed_item):
        needed_npc.update(npc_drops.get(item, []))
        needed_obj.update(obj_drops.get(item, []))

    def convert_spawns(raw_list):
        pts = []
        for mmap, wx, wy in raw_list:
            got = world_to_pct(transforms, mmap, wx, wy)
            if got:
                pts.append(got)
        return cluster(pts)

    npcs = {}
    for nid in needed_npc:
        packed = convert_spawns(npc_raw.get(nid, []))
        npcs[nid] = {"name": npc_name.get(nid, ""), "spawns": packed}
    objects = {}
    for oid in needed_obj:
        packed = convert_spawns(obj_raw.get(oid, []))
        objects[oid] = {"name": obj_name.get(oid, ""), "spawns": packed}
    items = {}
    for iid in needed_item:
        nd = sorted(set(npc_drops.get(iid, [])))
        od = sorted(set(obj_drops.get(iid, [])))
        if nd or od:
            items[iid] = {"npcDrops": nd, "objDrops": od}

    # Coordinate accuracy against Forever-verified Human 1-10 NPCs.
    validation = []
    for nid, (ui, ex, ey, label) in KNOWN.items():
        packed = npcs.get(nid, {}).get("spawns") or convert_spawns(npc_raw.get(nid, []))
        got = None
        if packed:
            for block in packed:
                if block[0] == ui and block[1]:
                    got = block[1][0]
                    break
            if not got:
                got = packed[0][1][0]
                ui = packed[0][0]
        err = None
        if got:
            err = round(((got[0] - ex) ** 2 + (got[1] - ey) ** 2) ** 0.5, 2)
        validation.append({
            "npc": nid,
            "name": label,
            "expected": [ui, ex, ey],
            "got": [ui] + list(got) if got else None,
            "err": err,
        })
        print("validate", label, "got", got, "err", err, file=sys.stderr)

    os.makedirs(os.path.dirname(args.out) or ".", exist_ok=True)
    with open(args.out, "w", encoding="utf-8") as out:
        out.write("-- Generated by tools/extract_serverdb.py from cMaNGOS classic-db (GPL-3.0).\n")
        out.write("-- Do not edit by hand. See tools/SOURCES.md.\n")
        out.write("local n=nil\n")
        out.write("return {\n")
        out.write("source='cMaNGOS classic-db ClassicDB_1_12_1_z2815',\n")
        out.write("license='GPL-3.0',\n")
        out.write("quests={\n")
        for qid in sorted(quests):
            q = quests[qid]
            out.write(
                "[%d]={name=\"%s\",qlevel=%d,minlevel=%d,races=%d,classes=%d,zone=%d,next=%d,"
                "dungeon=%s,repeatable=%s,sn=%s,so=%s,si=%s,en=%s,eo=%s,preS=%s,excl=%s,oc=%s,oo=%s,oi=%s},\n"
                % (
                    qid, lua_escape(q["name"]), q["qlevel"], q["minlevel"], q["races"], q["classes"],
                    q["zone"], q["next"],
                    "true" if q["dungeon"] else "false",
                    "true" if q["repeatable"] else "false",
                    lua_list(q["sn"]), lua_list(q["so"]), lua_list(q["si"]),
                    lua_list(q["en"]), lua_list(q["eo"]),
                    lua_list(q["preS"]), lua_list(q["excl"]),
                    lua_list(q["oc"]), lua_list(q["oo"]), lua_list(q["oi"]),
                )
            )
        out.write("},\nnpcs={\n")
        for nid in sorted(npcs):
            e = npcs[nid]
            out.write('[%d]={name="%s",spawns=%s},\n' % (nid, lua_escape(e["name"]), lua_spawns(e["spawns"])))
        out.write("},\nobjects={\n")
        for oid in sorted(objects):
            e = objects[oid]
            out.write('[%d]={name="%s",spawns=%s},\n' % (oid, lua_escape(e["name"]), lua_spawns(e["spawns"])))
        out.write("},\nitems={\n")
        for iid in sorted(items):
            e = items[iid]
            out.write("[%d]={npcDrops=%s,objDrops=%s},\n" % (iid, lua_list(e["npcDrops"]), lua_list(e["objDrops"])))
        out.write("},\nvalidation={\n")
        for v in validation:
            got = "n" if not v["got"] else "{%s}" % ",".join(str(x) for x in v["got"])
            err = "n" if v["err"] is None else str(v["err"])
            out.write('[%d]={name="%s",expected={%s},got=%s,err=%s},\n' % (
                v["npc"], lua_escape(v["name"]),
                ",".join(str(x) for x in v["expected"]), got, err,
            ))
        out.write("},\n}\n")

    print("wrote", args.out, "quests", len(quests), "npcs", len(npcs), "objects", len(objects), file=sys.stderr)
    return 0


def _fixture_sql(chest_loot_id: int, loot_entry: int, npc_loot_entry: int = 800,
                 npc_spawn_entry: str = "(10,5003)", obj_spawn_entry: str = "(2,6003)") -> str:
    """A minimal dump in the real file order: each *_loot_template table is
    alphabetically before its *_template table, and creature / gameobject
    sort before their *_spawn_entry and spawn_group tables, so only the
    deferred resolves make the links work. npc_spawn_entry and
    obj_spawn_entry are the (guid, entry) rows of the side tables, written
    as literal SQL so a column swap in the extractor fails the check."""
    q = [0] * 60
    q[0], q[3], q[5], q[30] = 9001, 1, 1, "'Selfcheck Quest'"
    q[40] = 7001  # required item, from a chest
    q[41] = 7002  # required item, from creatures sharing LootId 800
    q[42] = 7003  # required item named only by a reference row
    q[56] = 5003  # kill: spawned only through creature_spawn_entry
    q[57] = 5004  # kill: spawned only through a creature spawn group
    q[58] = -6003  # object: spawned only through gameobject_spawn_entry
    q[59] = 5005  # kill: named only by a GAMEOBJECT spawn group holding guid 11
    go_t = [0] * 32
    go_t[0], go_t[1], go_t[3], go_t[9] = 6001, 3, "'Selfcheck Chest'", chest_loot_id
    # A questgiver whose data1 (a quest list) collides with the loot id.
    giver = [0] * 32
    giver[0], giver[1], giver[3], giver[9] = 6002, 2, "'Selfcheck Questgiver'", chest_loot_id
    # Two creatures whose entries differ from their shared LootId 800,
    # like the Naxxramas Plague Slimes.
    npcs = []
    for eid, name in ((5001, "'Selfcheck Slime A'"), (5002, "'Selfcheck Slime B'")):
        c = [0] * 60
        # 56 is LootId's place in the real CREATE TABLE, written literally
        # (not CREATURE_LOOT_ID_COL) so a wrong constant fails the check.
        c[0], c[1], c[56] = eid, name, 800
        npcs.append("(%s)" % ",".join(str(v) for v in c))
    for eid, name in ((5003, "'Selfcheck Panther'"), (5004, "'Selfcheck Grouped'"),
                      (5005, "'Selfcheck Not A Chest'")):
        c = [0] * 60
        c[0], c[1] = eid, name
        npcs.append("(%s)" % ",".join(str(v) for v in c))
    return "\n".join([
        # Columns: guid, id, map, spawnMask, position_x, position_y, ...
        # Guid 10 and 11 have id 0: their entries live in the side tables.
        "INSERT INTO `creature` VALUES (10,0,0,1,-9000,250,50,0,300,300,5,1),"
        "(11,0,0,1,-9010,260,50,0,300,300,5,1);",
        "INSERT INTO `creature_loot_template` VALUES (%d,7002,-100,0,1,1,0,''),"
        "(%d,7003,100,0,-7003,1,0,'');" % (npc_loot_entry, npc_loot_entry),
        "INSERT INTO `creature_spawn_entry` VALUES %s;" % npc_spawn_entry,
        "INSERT INTO `creature_template` VALUES %s;" % ",".join(npcs),
        "INSERT INTO `gameobject` VALUES (1,6001,0,1,-9000,250,50,0,0,0,0,0,300,300),"
        "(2,0,0,1,-9020,270,50,0,0,0,0,0,300,300);",
        "INSERT INTO `gameobject_loot_template` VALUES (%d,7001,-100,0,1,1,0,'');" % loot_entry,
        "INSERT INTO `gameobject_spawn_entry` VALUES %s;" % obj_spawn_entry,
        "INSERT INTO `gameobject_template` VALUES (%s),(%s);" % (
            ",".join(str(v) for v in go_t), ",".join(str(v) for v in giver)),
        "INSERT INTO `quest_template` VALUES (%s);" % ",".join(str(v) for v in q),
        # Columns: Id, Name, Type (0 creature, 1 gameobject), MaxCount, ...
        "INSERT INTO `spawn_group` VALUES (1,'Selfcheck creatures',0,0,0,0,0,0),"
        "(2,'Selfcheck objects',1,0,0,0,0,0);",
        # Columns: Id, Entry, MinCount, MaxCount, Chance.
        "INSERT INTO `spawn_group_entry` VALUES (1,5004,0,1,0),(2,5005,0,1,0);",
        # Columns: Id, Guid, SlotId, Chance. Group 2 is a gameobject group,
        # so creature guid 11 must not take its entry.
        "INSERT INTO `spawn_group_spawn` VALUES (1,11,-1,0),(2,11,-1,0);",
        "",
    ])


def selfcheck(maps: str) -> int:
    """Pass: a chest whose data1 names loot 500 yields objDrops={6001}, and
    a questgiver (type 2) with the same data1 is not linked. Creatures 5001
    and 5002 sharing LootId 800 both drop item 7002, and loot id 800 is not
    written as a creature id. A reference row (mincountOrRef < 0) is not
    read as an item drop. Id-0 spawns take their entries from
    creature_spawn_entry (5003), a creature spawn group (5004) and
    gameobject_spawn_entry (6003); a gameobject group never credits a
    creature (5005).
    Negative controls: a gameobject loot row for template 999, a creature
    loot row for LootId 999, and each *_spawn_entry row written as
    (entry, guid) leave 100% unresolved, so the extractor must exit
    non-zero for each."""
    failures = []
    with tempfile.TemporaryDirectory() as tmp:
        sql = os.path.join(tmp, "fixture.sql")
        out = os.path.join(tmp, "server.lua")
        with open(sql, "w", encoding="utf-8") as f:
            f.write(_fixture_sql(500, 500))
        rc = main(["--sql", sql, "--maps", maps, "--out", out])
        text = open(out, encoding="utf-8").read() if os.path.exists(out) else ""
        objects = text.split("objects={", 1)[-1].split("items={", 1)[0]
        if rc != 0:
            failures.append("good fixture exited %d" % rc)
        if "[7001]={npcDrops=n,objDrops={6001}}" not in text:
            failures.append("item 7001 did not link to object 6001")
        if "[500]=" in objects:
            failures.append("loot id 500 was written as an object id")
        npcs = text.split("npcs={", 1)[-1].split("objects={", 1)[0]
        if "[7002]={npcDrops={5001,5002},objDrops=n}" not in text:
            failures.append("item 7002 did not link to both creatures sharing LootId 800")
        if "[800]=" in npcs:
            failures.append("LootId 800 was written as a creature id")
        if "[7003]=" in text.split("items={", 1)[-1]:
            failures.append("a reference row was read as a drop of item 7003")
        if '[5003]={name="Selfcheck Panther",spawns={' not in npcs:
            failures.append("creature_spawn_entry guid 10 did not give 5003 a spawn")
        if '[5004]={name="Selfcheck Grouped",spawns={' not in npcs:
            failures.append("spawn group 1 did not give 5004 a spawn")
        if '[5005]={name="Selfcheck Not A Chest",spawns=n}' not in npcs:
            failures.append("a gameobject spawn group gave creature 5005 a spawn")
        if '[6003]={name="",spawns={' not in objects:
            failures.append("gameobject_spawn_entry guid 2 did not give 6003 a spawn")

        for label, fixture in (
            ("gameobject loot", _fixture_sql(500, 999)),
            ("creature loot", _fixture_sql(500, 500, 999)),
            # (entry, guid) instead of (guid, entry): every id-0 spawn of
            # that kind goes unresolved.
            ("creature spawn", _fixture_sql(500, 500, npc_spawn_entry="(5003,10)")),
            ("gameobject spawn", _fixture_sql(500, 500, obj_spawn_entry="(6003,2)")),
        ):
            with open(sql, "w", encoding="utf-8") as f:
                f.write(fixture)
            rc = main(["--sql", sql, "--maps", maps, "--out", out])
            if rc == 0:
                failures.append("negative control: unresolved %s did not fail" % label)
    for msg in failures:
        print("SELFCHECK FAIL:", msg, file=sys.stderr)
    print("selfcheck", "FAIL" if failures else "ok", file=sys.stderr)
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
