#!/usr/bin/env python3
"""Write DB/MapBounds.lua from tools/vendor/conversion.json.

Forever outdoor uiMap bounds (and Classic→Forever coefficients) so the
runtime can re-project a spawn that the extractor assigned to an overlapping
parent map (Barrens covering Dustwallow) onto the smaller real zone.

Does not scrape anything; conversion.json is already vendored (GPL-3.0).
"""

from __future__ import annotations

import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from coords import bounds_and_coef, load_transforms  # noqa: E402


def fmt(n: float) -> str:
    s = f"{n:.4f}".rstrip("0").rstrip(".")
    if s == "-0":
        s = "0"
    return s


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--maps", default="tools/vendor/conversion.json")
    ap.add_argument("--out", default="DB/MapBounds.lua")
    args = ap.parse_args()

    transforms = load_transforms(args.maps)
    rows = []
    for t in transforms:
        ui = t.get("ui_map_id")
        mmap = t.get("map_id")
        if ui is None or mmap is None:
            continue
        b, coef = bounds_and_coef(t)
        if not b:
            continue
        try:
            ui = int(ui)
            mmap = int(mmap)
        except (TypeError, ValueError):
            continue
        left, right = float(b["left"]), float(b["right"])
        top, bottom = float(b["top"]), float(b["bottom"])
        parts = [str(mmap), fmt(left), fmt(right), fmt(top), fmt(bottom)]
        if coef:
            parts.extend(fmt(v) for v in coef)
        rows.append((ui, "{" + ",".join(parts) + "}"))

    rows.sort(key=lambda r: r[0])
    body = [
        "-- Generated from tools/vendor/conversion.json. Do not edit by hand.",
        "-- B[uiMapID]={continent,left,right,top,bottom[,sx,ox,sy,oy]}",
        "local ns=TrueLevel",
        "ns._QD=ns._QD or {}",
        "local B={}",
        "ns._QD.B=B",
    ]
    for ui, row in rows:
        body.append(f"B[{ui}]={row}")
    body.append("")
    os.makedirs(os.path.dirname(args.out) or ".", exist_ok=True)
    with open(args.out, "w", encoding="utf-8") as f:
        f.write("\n".join(body))
    print(f"wrote {args.out} maps={len(rows)}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
