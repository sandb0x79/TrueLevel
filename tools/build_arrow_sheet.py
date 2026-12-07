#!/usr/bin/env python3
"""Pre-render a TomTom-style 3D ground-arrow sprite sheet.

The arrow is an extruded chevron lying on the XY plane (Y forward, X right,
Z up). A fixed camera looks down at ~50 degrees. Each frame is that mesh
yawed about Z. Frame 0 points straight into the screen (away from camera).

Output: Textures/Arrow3D.tga — 1024x1024, 8x8 grid, 64 frames of 128px.
Optional PNG preview of eight compass headings.

Usage:
  python3 tools/build_arrow_sheet.py
  python3 tools/build_arrow_sheet.py --preview /tmp/arrow_headings.png
"""
from __future__ import annotations

import argparse
import math
import struct
import sys
from pathlib import Path

import numpy as np

N_FRAMES = 64
COLS = 8
ROWS = 8
SHEET = 1024
CELL = SHEET // COLS  # 128
ELEVATION_DEG = 52.0
# Camera sits south of origin, looking north (+Y). Yaw 0 = +Y = into the screen.
CAM_DIST = 3.15
FOCAL = 2.35
# Gold (linear-ish). Top face is lit; sides are a darker bevel.
GOLD = np.array([1.00, 0.84, 0.22], dtype=np.float64)
GOLD_DARK = np.array([0.42, 0.24, 0.04], dtype=np.float64)
AMBIENT = 0.36
DIFFUSE = 0.82
LIGHT = np.array([-0.38, -0.42, 0.82], dtype=np.float64)
LIGHT = LIGHT / np.linalg.norm(LIGHT)
OUTLINE = np.array([0.12, 0.07, 0.02, 0.92], dtype=np.float64)
SS = 2  # supersample


def _norm(v: np.ndarray) -> np.ndarray:
    n = np.linalg.norm(v)
    if n < 1e-12:
        return v
    return v / n


def chevron_ring(scale: float) -> np.ndarray:
    """6-vertex chevron in XY, Y-forward. Not convex — triangulate by hand."""
    # tip, right wing, right notch, tail, left notch, left wing
    pts = np.array(
        [
            [0.00, 1.12],
            [0.82, -0.20],
            [0.30, -0.02],
            [0.00, -0.78],
            [-0.30, -0.02],
            [-0.82, -0.20],
        ],
        dtype=np.float64,
    )
    c = pts.mean(axis=0)
    pts = (pts - c) * scale
    return pts


# Top-face triangles (CCW from +Z) into the 6-ring.
TOP_TRIS = ((0, 1, 2), (0, 2, 4), (0, 4, 5), (2, 3, 4))
RING_EDGES = ((0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (5, 0))


def build_mesh() -> tuple[np.ndarray, list[tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]]]:
    """Return (vertices Nx3, triangles as (i0,i1,i2,base_rgb) wait — return faces.

    Faces: list of (v0, v1, v2) world-space triangles + a face kind:
      'top' | 'side' | 'bottom'
    """
    top_xy = chevron_ring(1.00)
    bot_xy = chevron_ring(1.10)  # slightly larger bottom = bevel
    top_z = 0.34
    bot_z = 0.0
    top = np.column_stack([top_xy, np.full(6, top_z)])
    bot = np.column_stack([bot_xy, np.full(6, bot_z)])
    verts = np.vstack([top, bot])  # 0-5 top, 6-11 bottom

    faces: list[tuple[int, int, int, str]] = []
    for a, b, c in TOP_TRIS:
        faces.append((a, b, c, "top"))
    # Bottom, CW when viewed from +Z so the underside faces -Z.
    for a, b, c in TOP_TRIS:
        faces.append((c + 6, b + 6, a + 6, "bottom"))
    for a, b in RING_EDGES:
        # outward side quad: top a-b, bottom b-a
        faces.append((a, b, b + 6, "side"))
        faces.append((a, b + 6, a + 6, "side"))
    return verts, faces


def yaw_z(verts: np.ndarray, yaw: float) -> np.ndarray:
    c, s = math.cos(yaw), math.sin(yaw)
    r = np.array([[c, -s, 0.0], [s, c, 0.0], [0.0, 0.0, 1.0]])
    return verts @ r.T


def camera() -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    elev = math.radians(ELEVATION_DEG)
    eye = np.array(
        [0.0, -CAM_DIST * math.cos(elev), CAM_DIST * math.sin(elev)],
        dtype=np.float64,
    )
    target = np.array([0.0, 0.02, 0.10], dtype=np.float64)
    forward = _norm(target - eye)
    right = _norm(np.cross(forward, np.array([0.0, 0.0, 1.0])))
    up = np.cross(right, forward)
    return eye, right, up, forward


def project(pts: np.ndarray, eye, right, up, forward, w: int, h: int) -> np.ndarray:
    rel = pts - eye
    x = rel @ right
    y = rel @ up
    z = rel @ forward
    z = np.maximum(z, 1e-4)
    u = (x / z) * FOCAL
    v = (y / z) * FOCAL
    px = (u * 0.5 + 0.5) * (w - 1)
    py = (-v * 0.5 + 0.5) * (h - 1)
    out = np.column_stack([px, py, z])
    return out


def shade(normal: np.ndarray, kind: str) -> np.ndarray:
    n = _norm(normal)
    ndotl = float(max(0.0, n @ LIGHT))
    if kind == "top":
        base = GOLD
        wrap = 0.18
        spec = (max(0.0, n @ LIGHT) ** 12) * 0.35
    elif kind == "bottom":
        base = GOLD_DARK * 0.55
        wrap = 0.0
        spec = 0.0
        ndotl *= 0.35
    else:
        # Side bevel: mix toward dark gold; faces more horizontal stay brighter.
        lift = max(0.0, n[2])
        base = GOLD * (0.35 + 0.45 * lift) + GOLD_DARK * (0.65 - 0.45 * lift)
        wrap = 0.08
        spec = 0.0
    rgb = base * (AMBIENT + wrap + DIFFUSE * ndotl) + spec * np.array([1.0, 0.95, 0.7])
    return np.clip(rgb, 0.0, 1.0)


def raster_triangle(
    color: np.ndarray,
    zbuf: np.ndarray,
    p0: np.ndarray,
    p1: np.ndarray,
    p2: np.ndarray,
    rgb: np.ndarray,
) -> None:
    h, w = zbuf.shape
    xs = np.array([p0[0], p1[0], p2[0]])
    ys = np.array([p0[1], p1[1], p2[1]])
    minx = max(0, int(math.floor(xs.min())))
    maxx = min(w - 1, int(math.ceil(xs.max())))
    miny = max(0, int(math.floor(ys.min())))
    maxy = min(h - 1, int(math.ceil(ys.max())))
    if minx > maxx or miny > maxy:
        return
    area = (p1[0] - p0[0]) * (p2[1] - p0[1]) - (p1[1] - p0[1]) * (p2[0] - p0[0])
    if abs(area) < 1e-6:
        return
    # Back-face cull in screen space (positive area = CCW = toward camera
    # after Y-down). Keep both sides of the extrusion; skip only degenerates.
    X, Y = np.meshgrid(
        np.arange(minx, maxx + 1, dtype=np.float64),
        np.arange(miny, maxy + 1, dtype=np.float64),
    )
    w0 = (p1[0] - X) * (p2[1] - Y) - (p1[1] - Y) * (p2[0] - X)
    w1 = (p2[0] - X) * (p0[1] - Y) - (p2[1] - Y) * (p0[0] - X)
    w2 = (p0[0] - X) * (p1[1] - Y) - (p0[1] - Y) * (p1[0] - X)
    if area > 0:
        mask = (w0 >= 0) & (w1 >= 0) & (w2 >= 0)
    else:
        mask = (w0 <= 0) & (w1 <= 0) & (w2 <= 0)
    if not np.any(mask):
        return
    inv = 1.0 / area
    a0 = w0 * inv
    a1 = w1 * inv
    a2 = w2 * inv
    # Perspective-ish z: interpolate 1/z then invert.
    iz = a0 / p0[2] + a1 / p1[2] + a2 / p2[2]
    z = 1.0 / np.maximum(iz, 1e-8)
    sl = zbuf[miny : maxy + 1, minx : maxx + 1]
    closer = mask & (z < sl)
    if not np.any(closer):
        return
    sl[closer] = z[closer]
    dest = color[miny : maxy + 1, minx : maxx + 1]
    dest[closer, 0] = rgb[0]
    dest[closer, 1] = rgb[1]
    dest[closer, 2] = rgb[2]
    dest[closer, 3] = 1.0


def outline(color: np.ndarray, radii: tuple[int, ...] = (1, 2, 3)) -> np.ndarray:
    """Dark soft ring around the silhouette. radii are in supersampled pixels."""
    alpha = color[:, :, 3]
    filled = alpha > 0.15
    out = color.copy()
    h, w = alpha.shape
    # Cheaper than a full convolution: max-filter via shifts.
    dilated = filled.copy()
    prev = filled
    fade = {1: 0.95, 2: 0.62, 3: 0.28}
    for r in range(1, max(radii) + 1):
        nxt = dilated.copy()
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                if dx == 0 and dy == 0:
                    continue
                shifted = np.zeros_like(dilated)
                y0, y1 = max(0, dy), h + min(0, dy)
                x0, x1 = max(0, dx), w + min(0, dx)
                shifted[y0:y1, x0:x1] = dilated[
                    y0 - dy : y1 - dy, x0 - dx : x1 - dx
                ]
                nxt |= shifted
        ring = nxt & ~filled
        if r in fade:
            a = fade[r]
            paint = ring & (out[:, :, 3] < 0.2)
            out[paint, 0] = OUTLINE[0]
            out[paint, 1] = OUTLINE[1]
            out[paint, 2] = OUTLINE[2]
            out[paint, 3] = np.maximum(out[paint, 3], a)
        dilated = nxt
        prev = nxt
    return out


def downsample(img: np.ndarray, factor: int) -> np.ndarray:
    h, w, c = img.shape
    img = img.reshape(h // factor, factor, w // factor, factor, c)
    return img.mean(axis=(1, 3))


def render_yaw(verts: np.ndarray, faces, yaw: float, size: int) -> np.ndarray:
    ss = size * SS
    world = yaw_z(verts, yaw)
    eye, right, up, forward = camera()
    proj = project(world, eye, right, up, forward, ss, ss)
    color = np.zeros((ss, ss, 4), dtype=np.float64)
    zbuf = np.full((ss, ss), 1e9, dtype=np.float64)
    for i0, i1, i2, kind in faces:
        v0, v1, v2 = world[i0], world[i1], world[i2]
        n = np.cross(v1 - v0, v2 - v0)
        rgb = shade(n, kind)
        raster_triangle(color, zbuf, proj[i0], proj[i1], proj[i2], rgb)
    color = outline(color)
    color = downsample(color, SS)
    return np.clip(color, 0.0, 1.0)


def center_on_cell(frame: np.ndarray, cell: int) -> np.ndarray:
    """Place the opaque blob in the middle of a cell x cell canvas."""
    alpha = frame[:, :, 3]
    ys, xs = np.where(alpha > 0.08)
    out = np.zeros((cell, cell, 4), dtype=np.float64)
    if len(xs) == 0:
        return out
    cx = 0.5 * (xs.min() + xs.max())
    cy = 0.5 * (ys.min() + ys.max())
    h, w = frame.shape[:2]
    # Paste frame so (cx,cy) lands on cell center.
    dest_cx = (cell - 1) / 2.0
    dest_cy = (cell - 1) / 2.0
    ox = int(round(dest_cx - cx))
    oy = int(round(dest_cy - cy))
    x0 = max(0, ox)
    y0 = max(0, oy)
    x1 = min(cell, ox + w)
    y1 = min(cell, oy + h)
    sx0 = x0 - ox
    sy0 = y0 - oy
    sx1 = sx0 + (x1 - x0)
    sy1 = sy0 + (y1 - y0)
    out[y0:y1, x0:x1] = frame[sy0:sy1, sx0:sx1]
    return out


def write_tga(path: Path, rgba: np.ndarray) -> None:
    """Uncompressed 32-bit TGA, bottom-left origin, BGRA (matches shipped Arrow.tga)."""
    h, w = rgba.shape[:2]
    u8 = np.clip(np.round(rgba * 255.0), 0, 255).astype(np.uint8)
    bgra = u8[::-1, :, [2, 1, 0, 3]].tobytes()
    header = bytes([0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0]) + struct.pack(
        "<HHBB", w, h, 32, 8
    )
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(header + bgra)


def write_preview_png(path: Path, frames: list[np.ndarray]) -> None:
    from PIL import Image, ImageDraw, ImageFont

    # Eight headings at 45°: frames 0,8,16,24,32,40,48,56
    labels = [
        "0  fwd",
        "45",
        "90  left",
        "135",
        "180  toward",
        "225",
        "270  right",
        "315",
    ]
    idxs = [0, 8, 16, 24, 32, 40, 48, 56]
    pad = 16
    label_h = 28
    cell = frames[0].shape[0]
    W = pad + 8 * (cell + pad)
    H = pad + cell + label_h + pad
    canvas = np.zeros((H, W, 4), dtype=np.float64)
    canvas[:, :] = (0.12, 0.12, 0.12, 1.0)
    for i, fi in enumerate(idxs):
        x = pad + i * (cell + pad)
        y = pad
        canvas[y : y + cell, x : x + cell] = frames[fi]
    u8 = np.clip(np.round(canvas * 255.0), 0, 255).astype(np.uint8)
    im = Image.fromarray(u8, "RGBA")
    draw = ImageDraw.Draw(im)
    try:
        font = ImageFont.truetype(
            "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 13
        )
    except OSError:
        font = ImageFont.load_default()
    for i, lab in enumerate(labels):
        x = pad + i * (cell + pad) + 4
        y = pad + cell + 6
        draw.text((x, y), lab, fill=(230, 210, 140, 255), font=font)
    path.parent.mkdir(parents=True, exist_ok=True)
    im.save(path)
    print(f"wrote preview {path} ({im.size[0]}x{im.size[1]})")


def build_sheet(out_tga: Path, preview: Path | None) -> None:
    verts, faces = build_mesh()
    frames: list[np.ndarray] = []
    render_size = 192  # overscan; centered into 128
    for i in range(N_FRAMES):
        yaw = i * (2.0 * math.pi / N_FRAMES)
        raw = render_yaw(verts, faces, yaw, render_size)
        frames.append(center_on_cell(raw, CELL))
        if (i + 1) % 16 == 0:
            print(f"  rendered {i + 1}/{N_FRAMES}", flush=True)
    sheet = np.zeros((SHEET, SHEET, 4), dtype=np.float64)
    for i, fr in enumerate(frames):
        col = i % COLS
        row = i // COLS
        y0 = row * CELL
        x0 = col * CELL
        sheet[y0 : y0 + CELL, x0 : x0 + CELL] = fr
    write_tga(out_tga, sheet)
    print(f"wrote {out_tga} {SHEET}x{SHEET} {N_FRAMES} frames {COLS}x{ROWS}")
    if preview is not None:
        write_preview_png(preview, frames)


def main(argv: list[str] | None = None) -> int:
    root = Path(__file__).resolve().parents[1]
    p = argparse.ArgumentParser(description=__doc__.split("\n\n", 1)[0])
    p.add_argument(
        "--out",
        type=Path,
        default=root / "Textures" / "Arrow3D.tga",
        help="TGA path (default: Textures/Arrow3D.tga)",
    )
    p.add_argument(
        "--preview",
        type=Path,
        default=None,
        help="Optional PNG of 8 sample headings",
    )
    args = p.parse_args(argv)
    build_sheet(args.out, args.preview)
    return 0


if __name__ == "__main__":
    sys.exit(main())
