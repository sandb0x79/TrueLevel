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
gameobject loot rows name a loot template that no chest or node uses (see
check_loot_resolution). --selfcheck runs the pipeline on a tiny built-in
dump and proves the guard trips.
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
}

# Largest share of gameobject_loot_template rows allowed to name a loot id
# that no gameobject_template data1 uses. ClassicDB z2815 (2026-12-08):
# 0 of 12548 unresolved. Reading data1 from the wrong column (index 8) gave
# 12473 of 12548 (99.4%), and reading the loot table before the templates
# without the deferred resolve gave 100%. 2% leaves room for a few orphan
# templates in another dump release and still trips on either bug.
MAX_UNRESOLVED_LOOT = 0.02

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


def check_loot_resolution(total: int, unresolved: int, n_loot_ids: int) -> Optional[str]:
    """Return an error message when loot resolution looks broken, else None."""
    if total and not n_loot_ids:
        return ("gameobject loot rows were read but no gameobject_template "
                "row gave a loot id: check the data1 column and table order")
    if total and unresolved > total * MAX_UNRESOLVED_LOOT:
        return ("%d of %d gameobject loot rows (%.1f%%) name no chest or node, "
                "over the %.0f%% bound: check the data1 column and table order"
                % (unresolved, total, 100.0 * unresolved / total, 100 * MAX_UNRESOLVED_LOOT))
    return None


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
        elif table == "creature":
            for row in parse_sql_tuples(body):
                cid = i(row, 1)
                mmap = i(row, 2)
                wx = float(row[4] or 0)
                wy = float(row[5] or 0)
                if cid and mmap in (0, 1):
                    npc_raw[cid].append((mmap, wx, wy))
        elif table == "gameobject":
            for row in parse_sql_tuples(body):
                oid = i(row, 1)
                mmap = i(row, 2)
                wx = float(row[4] or 0)
                wy = float(row[5] or 0)
                if oid and mmap in (0, 1):
                    obj_raw[oid].append((mmap, wx, wy))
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
                entry, item, chance = i(row, 0), i(row, 1), row[2] if len(row) > 2 else 0
                # Negative chance = quest-required drop; still a source.
                if entry and item:
                    npc_drops[item].append(entry)
        elif table == "gameobject_loot_template":
            for row in parse_sql_tuples(body):
                entry, item = i(row, 0), i(row, 1)
                if entry and item:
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

    # Loot template id -> gameobject ids, now that every template is read.
    # An entry no chest or node names is dropped, never kept as an object id.
    # Guard: an empty lookup here means every row below goes unresolved.
    if go_loot_rows and not go_loot_to_obj:
        print("ERROR: no gameobject_template loot ids before resolving loot rows", file=sys.stderr)
        return 2
    unresolved = 0
    for entry, item in go_loot_rows:
        oids = go_loot_to_obj.get(entry)
        if not oids:
            unresolved += 1
            continue
        for oid in oids:
            obj_drops[item].append(oid)
    print("gameobject loot rows", len(go_loot_rows), "unresolved", unresolved, file=sys.stderr)
    problem = check_loot_resolution(len(go_loot_rows), unresolved, len(go_loot_to_obj))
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


def _fixture_sql(chest_loot_id: int, loot_entry: int) -> str:
    """A minimal dump in the real file order: gameobject_loot_template is
    alphabetically before gameobject_template, so only the deferred resolve
    makes the link work."""
    q = [0] * 60
    q[0], q[3], q[5], q[30] = 9001, 1, 1, "'Selfcheck Quest'"
    q[40] = 7001  # required item
    go_t = [0] * 32
    go_t[0], go_t[1], go_t[3], go_t[9] = 6001, 3, "'Selfcheck Chest'", chest_loot_id
    # A questgiver whose data1 (a quest list) collides with the loot id.
    giver = [0] * 32
    giver[0], giver[1], giver[3], giver[9] = 6002, 2, "'Selfcheck Questgiver'", chest_loot_id
    return "\n".join([
        "INSERT INTO `gameobject_loot_template` VALUES (%d,7001,-100,0,1,1,0,'');" % loot_entry,
        "INSERT INTO `gameobject_template` VALUES (%s),(%s);" % (
            ",".join(str(v) for v in go_t), ",".join(str(v) for v in giver)),
        "INSERT INTO `gameobject` VALUES (1,6001,0,1,-9000,250,50,0,0,0,0,0,300,300);",
        "INSERT INTO `quest_template` VALUES (%s);" % ",".join(str(v) for v in q),
        "",
    ])


def selfcheck(maps: str) -> int:
    """Pass: a chest whose data1 names loot 500 yields objDrops={6001}, and
    a questgiver (type 2) with the same data1 is not linked.
    Negative control: a loot row for template 999 that no chest names is
    100% unresolved, so the extractor must exit non-zero."""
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

        with open(sql, "w", encoding="utf-8") as f:
            f.write(_fixture_sql(500, 999))
        rc = main(["--sql", sql, "--maps", maps, "--out", out])
        if rc == 0:
            failures.append("negative control: unresolved loot did not fail")
    for msg in failures:
        print("SELFCHECK FAIL:", msg, file=sys.stderr)
    print("selfcheck", "FAIL" if failures else "ok", file=sys.stderr)
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
