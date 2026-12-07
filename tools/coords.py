"""World (map, x, y) -> Forever uiMapID percent coords.

Mangos/VMaNGOS/cMaNGOS store ADT world coordinates:
  X increases north, Y increases west, Z is height.

Blizzard uiMap percents are 0–100 with (0,0) at the top-left of the map
texture. conversion.json (QuestieDB Forever, GPL-3.0) gives, per outdoor
map, the world-space bounds of that texture and an optional Classic→Forever
scale/offset when the assignment changed (Mulgore, EPL, Redridge, Stormwind).

  pctX = 100 * (left  - worldY) / (left  - right)
  pctY = 100 * (top   - worldX) / (top   - bottom)

If the map `changed`, apply Forever coefficients to those percents:

  foreverX = pctX * scale_x + offset_x
  foreverY = pctY * scale_y + offset_y

Bounds come from `target_bounds` (Forever) when present, else `source_bounds`.
We still apply coefficients when `changed` is true because some dumps list
identical numeric bounds with a non-identity transform.

This module does not scrape anything; it only consumes conversion.json.
"""

from __future__ import annotations

import json
from typing import Any, Dict, List, Optional, Tuple


def load_transforms(path: str) -> List[Dict[str, Any]]:
    with open(path, "r", encoding="utf-8") as f:
        data = json.load(f)
    return list(data.get("geometry", {}).get("transforms", []))


def _bounds(t: Dict[str, Any]) -> Optional[Dict[str, float]]:
    b = t.get("target_bounds") or t.get("source_bounds")
    if not b:
        return None
    return {k: float(b[k]) for k in ("left", "right", "top", "bottom")}


def _contains(b: Dict[str, float], wx: float, wy: float, pad: float = 80.0) -> bool:
    left, right, top, bottom = b["left"], b["right"], b["top"], b["bottom"]
    ymin, ymax = (right, left) if left > right else (left, right)
    xmin, xmax = (bottom, top) if top > bottom else (top, bottom)
    return (xmin - pad) <= wx <= (xmax + pad) and (ymin - pad) <= wy <= (ymax + pad)


def world_to_pct(
    transforms: List[Dict[str, Any]],
    map_id: int,
    world_x: float,
    world_y: float,
) -> Optional[Tuple[int, float, float]]:
    """Return (uiMapID, pctX, pctY) or None if the point is not on an outdoor map."""
    best = None
    best_edge = None
    best_area = None
    for t in transforms:
        if t.get("map_id") is None or int(t.get("map_id")) != int(map_id):
            continue
        b = _bounds(t)
        if not b:
            continue
        if not _contains(b, world_x, world_y, pad=20.0):
            continue
        left, right, top, bottom = b["left"], b["right"], b["top"], b["bottom"]
        dw = left - right
        dh = top - bottom
        if abs(dw) < 1e-6 or abs(dh) < 1e-6:
            continue
        pct_x = 100.0 * (left - world_y) / dw
        pct_y = 100.0 * (top - world_x) / dh
        coef = t.get("coefficients") or {}
        if t.get("changed"):
            pct_x = pct_x * float(coef.get("scale_x") or 1) + float(coef.get("offset_x") or 0)
            pct_y = pct_y * float(coef.get("scale_y") or 1) + float(coef.get("offset_y") or 0)
        if pct_x < -2 or pct_x > 102 or pct_y < -2 or pct_y > 102:
            continue
        pct_x = max(0.0, min(100.0, pct_x))
        pct_y = max(0.0, min(100.0, pct_y))
        # Prefer the smallest containing map (Dustwallow over Barrens, whose
        # texture covers the marsh), then the more interior assignment for
        # similar-sized neighbors (Hillsbrad / Arathi border camps).
        edge = min(pct_x, pct_y, 100.0 - pct_x, 100.0 - pct_y)
        area = abs(dw) * abs(dh)
        better = False
        if best is None:
            better = True
        elif area < (best_area or 1e18) * 0.85:
            better = True
        elif (best_area or 0) < area * 0.85:
            better = False
        elif edge > (best_edge or 0) + 1.5:
            better = True
        elif abs(edge - (best_edge or 0)) <= 1.5 and area < (best_area or 1e18):
            better = True
        if better:
            best = (int(t["ui_map_id"]), round(pct_x, 1), round(pct_y, 1))
            best_edge = edge
            best_area = area
    return best


def cluster(points: List[Tuple[int, float, float]], maxn: int = 4) -> List[List]:
    """points: (uiMapID, x, y) -> packed [[ui, [[x,y], ...]], ...]"""
    by_ui: Dict[int, List[Tuple[float, float]]] = {}
    for ui, x, y in points:
        if x < 0 or y < 0 or x > 100 or y > 100:
            continue
        by_ui.setdefault(int(ui), []).append((x, y))
    packed = []
    for ui, pts in sorted(by_ui.items()):
        if len(pts) <= maxn:
            packed.append([ui, [[round(x, 1), round(y, 1)] for x, y in pts[:maxn]]])
            continue
        cells: Dict[Tuple[int, int], List[float]] = {}
        for x, y in pts:
            k = (int(x // 8), int(y // 8))
            c = cells.get(k)
            if not c:
                c = [0.0, 0.0, 0.0]
                cells[k] = c
            c[0] += 1
            c[1] += x
            c[2] += y
        ranked = sorted(cells.values(), key=lambda c: -c[0])
        packed.append([
            ui,
            [[round(c[1] / c[0], 1), round(c[2] / c[0], 1)] for c in ranked[:maxn]],
        ])
    return packed or None
