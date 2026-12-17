#!/usr/bin/env python3
"""Creature and gameobject spawn rows, with the entry of every id-0 spawn
resolved through the cMaNGOS side tables. The one place any tools/ script
reads the `creature` or `gameobject` INSERTs (tests/spawn_reader_spec.lua
fails when another script does).

cMaNGOS writes id 0 for a spawn that picks its entry at load time, from
creature_spawn_entry / gameobject_spawn_entry (guid, entry) or from the
spawn_group_entry list of its spawn group. A script that reads only the id
column silently drops those spawns: ClassicDB z2815 has 2802 creature and
3614 gameobject rows with id 0 (Shadowmaw Panther 684: all 77 spawns).

Usage from an extractor:

    reader = SpawnReader()
    WANTED = {...} | reader.tables
    for table, stmt in iter_inserts(sql, WANTED):
        ...
        elif table in reader.tables:
            reader.feed(table, parse_sql_tuples(body))
    problem = reader.resolve()   # after the pass: side tables sort later
    if problem: print("ERROR:", problem); return 2
    reader.npc_raw[entry]  -> [(map, x, y), ...]   (maps 0 and 1 only)
    reader.obj_raw[entry]  -> [(map, x, y), ...]

    python tools/spawns.py --selfcheck
"""

from __future__ import annotations

import argparse
import sys
from collections import defaultdict
from typing import Any, Dict, Iterable, List, Optional, Tuple

# Largest share of id-0 spawn rows that no side table gives an entry.
# ClassicDB z2815 (2026-12-08): 2 of 2802 creature and 0 of 3614
# gameobject id-0 rows resolve to nothing. Reading the side tables with
# swapped columns, or not reading them, leaves 100% unresolved.
MAX_UNRESOLVED_SPAWNS = 0.02

# The spawn tables; also the kind names in messages.
NPC_TABLE = "creature"
OBJ_TABLE = "gameobject"

# spawn_group.Type: 0 creature group, 1 gameobject group.
SPAWN_GROUP_TYPE = {NPC_TABLE: 0, OBJ_TABLE: 1}


def _int(row: List[Any], idx: int) -> int:
    if idx >= len(row) or row[idx] is None:
        return 0
    try:
        return int(row[idx])
    except (TypeError, ValueError):
        return 0


def _float(row: List[Any], idx: int) -> float:
    if idx >= len(row) or row[idx] is None:
        return 0.0
    try:
        return float(row[idx])
    except (TypeError, ValueError):
        return 0.0


def check_spawn_resolution(kind: str, total: int, unresolved: int) -> Optional[str]:
    """Return an error message when too many id-0 spawn rows found no entry."""
    if total and unresolved > total * MAX_UNRESOLVED_SPAWNS:
        return ("%d of %d %s spawn rows with id 0 (%.1f%%) have no entry in the "
                "*_spawn_entry or spawn_group_entry tables, over the %.0f%% bound: "
                "check the side table columns"
                % (unresolved, total, kind, 100.0 * unresolved / total,
                   100 * MAX_UNRESOLVED_SPAWNS))
    return None


class SpawnReader:
    """Collects spawn rows and side tables during one pass over a dump,
    then resolve() credits each spawn to every entry it can be."""

    def __init__(self, npcs: bool = True, objects: bool = True):
        self.kinds = [k for k, on in ((NPC_TABLE, npcs), (OBJ_TABLE, objects)) if on]
        self.tables = {"spawn_group", "spawn_group_entry", "spawn_group_spawn"}
        if npcs:
            self.tables |= {NPC_TABLE, NPC_TABLE + "_spawn_entry"}
        if objects:
            self.tables |= {OBJ_TABLE, OBJ_TABLE + "_spawn_entry"}
        # Per kind: spawn rows (guid, id, map, x, y) and guid -> entries.
        self.rows: Dict[str, List[Tuple[int, int, int, float, float]]] = {k: [] for k in self.kinds}
        self.spawn_entry: Dict[str, Dict[int, List[int]]] = {k: defaultdict(list) for k in self.kinds}
        self.group_type: Dict[int, int] = {}  # spawn group id -> Type
        self.group_entries: Dict[int, List[int]] = defaultdict(list)  # group -> entries
        self.group_of_guid: Dict[int, List[int]] = defaultdict(list)  # guid -> groups
        # Filled by resolve(): entry -> [(map, x, y)], maps 0 and 1 only.
        self.npc_raw: Dict[int, List[Tuple[int, float, float]]] = defaultdict(list)
        self.obj_raw: Dict[int, List[Tuple[int, float, float]]] = defaultdict(list)
        # Also filled by resolve(): kind -> entry -> map -> spawn count, every
        # map (instances too). tools/nospawn_sources.py reads it to tell an
        # instance-only entity from one with no spawn row at all.
        self.maps: Dict[str, Dict[int, Dict[int, int]]] = {
            k: defaultdict(lambda: defaultdict(int)) for k in self.kinds}

    def feed(self, table: str, rows: Iterable[List[Any]]) -> None:
        """Read the parsed rows of one INSERT into a table in self.tables."""
        if table in (NPC_TABLE, OBJ_TABLE):
            # Columns: guid, id, map, spawnMask, position_x, position_y.
            dest = self.rows[table]
            for row in rows:
                dest.append((_int(row, 0), _int(row, 1), _int(row, 2),
                             _float(row, 4), _float(row, 5)))
        elif table in (NPC_TABLE + "_spawn_entry", OBJ_TABLE + "_spawn_entry"):
            # Columns: guid, entry. One row per entry the spawn may be.
            dest_map = self.spawn_entry[table[: -len("_spawn_entry")]]
            for row in rows:
                guid, entry = _int(row, 0), _int(row, 1)
                if guid and entry:
                    dest_map[guid].append(entry)
        elif table == "spawn_group":
            # Columns: Id, Name, Type, ...
            for row in rows:
                self.group_type[_int(row, 0)] = _int(row, 2)
        elif table == "spawn_group_entry":
            # Columns: Id, Entry, MinCount, MaxCount, Chance.
            for row in rows:
                if _int(row, 1):
                    self.group_entries[_int(row, 0)].append(_int(row, 1))
        elif table == "spawn_group_spawn":
            # Columns: Id, Guid, SlotId, Chance.
            for row in rows:
                self.group_of_guid[_int(row, 1)].append(_int(row, 0))

    def _resolve_kind(self, kind: str, raw: Dict[int, List[Tuple[int, float, float]]]) -> Optional[str]:
        """Add each spawn row to raw[entry] for every entry the spawn can be:
        its id when nonzero, every entry the *_spawn_entry table lists for
        its guid, and, when the id is 0, every entry of each spawn group of
        this kind that holds the guid. A creature guid and a gameobject guid
        can share a number, so a kind only looks at its own tables."""
        want_type = SPAWN_GROUP_TYPE[kind]
        zero = unresolved = 0
        for guid, eid, mmap, wx, wy in self.rows[kind]:
            entries = set(self.spawn_entry[kind].get(guid, []))
            if eid:
                entries.add(eid)
            else:
                zero += 1
                for gid in self.group_of_guid.get(guid, []):
                    if self.group_type.get(gid) == want_type:
                        entries.update(self.group_entries.get(gid, []))
                if not entries:
                    unresolved += 1
            for e in entries:
                self.maps[kind][e][mmap] += 1
            if mmap in (0, 1):
                for e in sorted(entries):
                    raw[e].append((mmap, wx, wy))
        print(kind, "spawn rows", len(self.rows[kind]), "id 0", zero, "unresolved",
              unresolved, file=sys.stderr)
        return check_spawn_resolution(kind, zero, unresolved)

    def resolve(self) -> Optional[str]:
        """Fill npc_raw / obj_raw. Call once, after the whole dump is read.
        Returns an error message when a kind is over MAX_UNRESOLVED_SPAWNS;
        the caller prints it and exits 2."""
        for kind in self.kinds:
            problem = self._resolve_kind(kind, self.npc_raw if kind == NPC_TABLE else self.obj_raw)
            if problem:
                return problem
        return None


def _fixture(npc_spawn_entry: List[List[int]], obj_spawn_entry: List[List[int]]) -> SpawnReader:
    """Feed parsed rows straight in. Columns are written as literals in the
    real cMaNGOS order (not through the reader's own column handling), and
    the side tables come after creature / gameobject, as in the dump."""
    r = SpawnReader()
    # creature: guid, id, map, spawnMask, position_x, position_y, ...
    r.feed("creature", [[10, 0, 0, 1, -9000.0, 250.0], [11, 0, 0, 1, -9010.0, 260.0],
                        [12, 4001, 0, 1, -9020.0, 270.0], [13, 4002, 30, 1, 0.0, 0.0]])
    r.feed("creature_spawn_entry", npc_spawn_entry)
    # gameobject: guid, id, map, spawnMask, position_x, position_y, ...
    r.feed("gameobject", [[2, 0, 1, 1, -100.0, 200.0]])
    r.feed("gameobject_spawn_entry", obj_spawn_entry)
    # spawn_group: Id, Name, Type (0 creature, 1 gameobject), ...
    r.feed("spawn_group", [[1, "creatures", 0, 0], [2, "objects", 1, 0]])
    # spawn_group_entry: Id, Entry, MinCount, MaxCount, Chance.
    r.feed("spawn_group_entry", [[1, 5004, 0, 1, 0], [2, 5005, 0, 1, 0]])
    # spawn_group_spawn: Id, Guid, SlotId, Chance. Group 2 is a gameobject
    # group, so creature guid 11 must not take entry 5005 from it.
    r.feed("spawn_group_spawn", [[1, 11, -1, 0], [2, 11, -1, 0]])
    return r


def selfcheck() -> int:
    """Positive: guid 10 (id 0) is 5003 via creature_spawn_entry, guid 11
    (id 0) is 5004 via creature group 1 and never 5005 from gameobject
    group 2, guid 12 keeps its id 4001, guid 13 (map 30) is not kept,
    gameobject guid 2 is 6003 via gameobject_spawn_entry.
    Negative control: the side table rows written as (entry, guid) leave
    every id-0 spawn of that kind unresolved, so resolve() must fail."""
    failures = []
    r = _fixture([[10, 5003]], [[2, 6003]])
    if r.resolve():
        failures.append("the good fixture tripped the guard")
    expect = {
        "creature_spawn_entry did not credit 5003": r.npc_raw.get(5003) == [(0, -9000.0, 250.0)],
        "spawn group 1 did not credit 5004": r.npc_raw.get(5004) == [(0, -9010.0, 260.0)],
        "a gameobject group credited creature 5005": 5005 not in r.npc_raw,
        "a nonzero id was not kept": r.npc_raw.get(4001) == [(0, -9020.0, 270.0)],
        "a spawn off maps 0 and 1 was kept": 4002 not in r.npc_raw,
        "gameobject_spawn_entry did not credit 6003": r.obj_raw.get(6003) == [(1, -100.0, 200.0)],
    }
    failures += [msg for msg, ok in expect.items() if not ok]
    for label, npc_rows, obj_rows in (("creature", [[5003, 10]], [[2, 6003]]),
                                      ("gameobject", [[10, 5003]], [[6003, 2]])):
        if not _fixture(npc_rows, obj_rows).resolve():
            failures.append("negative control: swapped %s_spawn_entry columns did not fail" % label)
    for msg in failures:
        print("SPAWNS SELFCHECK FAIL:", msg, file=sys.stderr)
    print("spawns selfcheck", "FAIL" if failures else "ok", file=sys.stderr)
    return 1 if failures else 0


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--selfcheck", action="store_true")
    if ap.parse_args().selfcheck:
        raise SystemExit(selfcheck())
    ap.print_help()
