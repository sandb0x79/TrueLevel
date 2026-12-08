#!/usr/bin/env python3
"""Pre-render a TomTom-style 3D ground-arrow sprite sheet.

The arrow is an extruded mesh lying on the XY plane (Y forward, X right, Z up):
a wide triangular head plus a shorter, slimmer shaft. A fixed camera looks
down at ~52 degrees. Each frame is that mesh yawed about Z. Frame 0 points
straight into the screen (away from camera).

Every heading's projected bounding box is scaled to sit inside ~80% of the
cell, leaving a transparent margin of at least 10% on all sides. Cell
corners and edge rows/columns are fully transparent (alpha 0).

Output: Textures/Arrow3D.tga — 1024x1024, 8x8 grid, 64 frames of 128px.
Optional PNG preview of eight compass headings on a checkerboard.

--down (0.16.8) renders the arrival sheet instead, Textures/ArrowDown.tga:
the same mesh pitched to point straight down (tip at the bottom, at the
NPC's feet), spun about the vertical axis across the same 64 frames, same
gold shading and margins, seen from a lower camera (see DOWN_ELEVATION_DEG).
Both faces are gold so no half of the
spin goes dark, and every frame shares one crop box so the spin axis stays
put instead of jittering with each frame's own bounding box.

Usage:
  python3 tools/build_arrow_sheet.py
  python3 tools/build_arrow_sheet.py --preview /tmp/arrow_headings.png
  python3 tools/build_arrow_sheet.py --down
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
MARGIN_FRAC = 0.10
ELEVATION_DEG = 52.0
# Camera sits south of origin, looking north (+Y). Yaw 0 = +Y = into the screen.
CAM_DIST = 3.7
FOCAL = 1.85
# Gold. Top face is lit; sides are a darker bevel so the tilt reads in 3D.
GOLD = np.array([1.00, 0.86, 0.22], dtype=np.float64)
GOLD_MID = np.array([0.78, 0.52, 0.10], dtype=np.float64)
GOLD_DARK = np.array([0.32, 0.16, 0.03], dtype=np.float64)
AMBIENT = 0.28
DIFFUSE = 0.90
LIGHT = np.array([-0.42, -0.28, 0.86], dtype=np.float64)
LIGHT = LIGHT / np.linalg.norm(LIGHT)
OUTLINE = np.array([0.10, 0.05, 0.01, 0.95], dtype=np.float64)
# Arrival sheet (--down). Seen from the 52 degree ground camera a standing
# arrow is squashed to about 60% of its height and its faces get almost no
# light from overhead, so it reads as a dull blob. It uses a lower camera
# and a light from the viewer's upper left instead; mesh, gold palette,
# shading model, cell size and margins are shared with the ground sheet.
DOWN_ELEVATION_DEG = 16.0
DOWN_LIGHT = np.array([-0.39, -0.39, 0.835], dtype=np.float64)
DOWN_LIGHT = DOWN_LIGHT / np.linalg.norm(DOWN_LIGHT)
SS = 2  # supersample
OPAQUE = 0.04  # alpha treated as solid for bbox / clip checks
RENDER_SIZE = 320  # overscan; must not clip before we fit into the cell


def _norm(v: np.ndarray) -> np.ndarray:
    n = np.linalg.norm(v)
    if n < 1e-12:
        return v
    return v / n


def arrow_ring(scale: float) -> np.ndarray:
    """7-vertex arrow in XY, Y-forward: wide head, short slim shaft."""
    # tip, r wing, r neck, r tail, l tail, l neck, l wing
    pts = np.array(
        [
            [0.00, 1.02],
            [0.98, 0.02],
            [0.18, 0.22],
            [0.18, -0.58],
            [-0.18, -0.58],
            [-0.18, 0.22],
            [-0.98, 0.02],
        ],
        dtype=np.float64,
    )
    c = pts.mean(axis=0)
    return (pts - c) * scale


N_RING = 7
# Top-face triangles (CCW from +Z). Head is 0-1-2 / 0-2-5 / 0-5-6; shaft 2-3-4 / 2-4-5.
TOP_TRIS = ((0, 1, 2), (0, 2, 5), (0, 5, 6), (2, 3, 4), (2, 4, 5))
RING_EDGES = ((0, 1), (1, 2), (2, 3), (3, 4), (4, 5), (5, 6), (6, 0))


def _stack_ring(xy: np.ndarray, z: float) -> np.ndarray:
    return np.column_stack([xy, np.full(len(xy), z)])


def build_mesh(
    two_sided: bool = False,
) -> tuple[np.ndarray, list[tuple[int, int, int, str]]]:
    """Three rings: bottom, chamfer lip, inset top. Strong extrusion.

    two_sided shades the bottom face like the top (the spinning arrival
    arrow shows both faces); the ground arrow keeps its dark underside.
    """
    bottom_kind = "top" if two_sided else "bottom"
    bot_xy = arrow_ring(1.12)
    lip_xy = arrow_ring(1.16)
    top_xy = arrow_ring(0.90)
    bot = _stack_ring(bot_xy, 0.00)
    lip = _stack_ring(lip_xy, 0.16)
    top = _stack_ring(top_xy, 0.62)
    verts = np.vstack([top, lip, bot])  # 0-6 top, 7-13 lip, 14-20 bottom

    def ring(level: int, i: int) -> int:
        return level * N_RING + i

    faces: list[tuple[int, int, int, str]] = []
    for a, b, c in TOP_TRIS:
        faces.append((ring(0, a), ring(0, b), ring(0, c), "top"))
    for a, b, c in TOP_TRIS:
        faces.append((ring(2, c), ring(2, b), ring(2, a), bottom_kind))
    for a, b in RING_EDGES:
        # Upper bevel: top → lip (outward chamfer).
        faces.append((ring(0, a), ring(0, b), ring(1, b), "bevel"))
        faces.append((ring(0, a), ring(1, b), ring(1, a), "bevel"))
        # Lower wall: lip → bottom.
        faces.append((ring(1, a), ring(1, b), ring(2, b), "side"))
        faces.append((ring(1, a), ring(2, b), ring(2, a), "side"))
    return verts, faces


def yaw_z(verts: np.ndarray, yaw: float) -> np.ndarray:
    c, s = math.cos(yaw), math.sin(yaw)
    r = np.array([[c, -s, 0.0], [s, c, 0.0], [0.0, 0.0, 1.0]])
    return verts @ r.T


def pitch_down(verts: np.ndarray) -> np.ndarray:
    """Stand the arrow on its tip: forward (+Y) becomes down (-Z).

    The slab is first centred on its own thickness so the vertical spin
    axis runs through the middle of the arrow, not along one face.
    """
    z = verts[:, 2]
    centred = verts.copy()
    centred[:, 2] = z - (z.min() + z.max()) / 2.0
    # Rotate -90 degrees about X: (x, y, z) -> (x, z, -y).
    return np.column_stack([centred[:, 0], centred[:, 2], -centred[:, 1]])


def camera(
    elevation_deg: float = ELEVATION_DEG,
) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    elev = math.radians(elevation_deg)
    eye = np.array(
        [0.0, -CAM_DIST * math.cos(elev), CAM_DIST * math.sin(elev)],
        dtype=np.float64,
    )
    target = np.array([0.0, 0.00, 0.22], dtype=np.float64)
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


def shade(normal: np.ndarray, kind: str, light: np.ndarray = LIGHT) -> np.ndarray:
    n = _norm(normal)
    ndotl = float(max(0.0, n @ light))
    if kind == "top":
        base = GOLD
        wrap = 0.22
        spec = (ndotl ** 10) * 0.42
    elif kind == "bevel":
        lift = max(0.0, n[2])
        base = GOLD_MID * (0.55 + 0.45 * lift) + GOLD_DARK * (0.45 - 0.25 * lift)
        wrap = 0.06
        spec = (ndotl ** 16) * 0.12
    elif kind == "bottom":
        base = GOLD_DARK * 0.45
        wrap = 0.0
        spec = 0.0
        ndotl *= 0.25
    else:
        lift = max(0.0, n[2])
        base = GOLD_DARK * (0.85 - 0.35 * lift) + GOLD_MID * (0.15 + 0.40 * lift)
        wrap = 0.04
        spec = 0.0
    rgb = base * (AMBIENT + wrap + DIFFUSE * ndotl) + spec * np.array(
        [1.0, 0.95, 0.65]
    )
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
    dilated = filled.copy()
    fade = {1: 0.95, 2: 0.55, 3: 0.22}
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
    return out


def downsample(img: np.ndarray, factor: int) -> np.ndarray:
    h, w, c = img.shape
    img = img.reshape(h // factor, factor, w // factor, factor, c)
    return img.mean(axis=(1, 3))


def render_yaw(
    verts: np.ndarray,
    faces,
    yaw: float,
    size: int,
    elevation_deg: float = ELEVATION_DEG,
    light: np.ndarray = LIGHT,
    two_sided: bool = False,
) -> np.ndarray:
    """two_sided turns each face's normal toward the camera before shading,
    so whichever face of the spinning arrival arrow is in view is lit."""
    ss = size * SS
    world = yaw_z(verts, yaw)
    eye, right, up, forward = camera(elevation_deg)
    proj = project(world, eye, right, up, forward, ss, ss)
    color = np.zeros((ss, ss, 4), dtype=np.float64)
    zbuf = np.full((ss, ss), 1e9, dtype=np.float64)
    for i0, i1, i2, kind in faces:
        v0, v1, v2 = world[i0], world[i1], world[i2]
        n = np.cross(v1 - v0, v2 - v0)
        if two_sided and n @ (eye - v0) < 0:
            n = -n
        rgb = shade(n, kind, light)
        raster_triangle(color, zbuf, proj[i0], proj[i1], proj[i2], rgb)
    color = outline(color)
    color = downsample(color, SS)
    return np.clip(color, 0.0, 1.0)


def opaque_bbox(frame: np.ndarray, thresh: float = OPAQUE):
    ys, xs = np.where(frame[:, :, 3] > thresh)
    if len(xs) == 0:
        return None
    return int(xs.min()), int(xs.max()), int(ys.min()), int(ys.max())


def assert_overscan_not_clipped(frames: list[np.ndarray]) -> None:
    """Raw renders must not touch the canvas edge, or we already lost pixels."""
    bad = []
    for i, fr in enumerate(frames):
        a = fr[:, :, 3]
        if (
            a[0, :].max() > OPAQUE
            or a[-1, :].max() > OPAQUE
            or a[:, 0].max() > OPAQUE
            or a[:, -1].max() > OPAQUE
        ):
            bad.append(i)
    if bad:
        raise SystemExit(
            f"overscan canvas clipped frames {bad[:8]} — pull camera back or enlarge RENDER_SIZE"
        )


def fit_frames_to_cells(
    frames: list[np.ndarray],
    cell: int,
    margin_frac: float = MARGIN_FRAC,
    common_bbox: bool = False,
) -> list[np.ndarray]:
    """Uniformly scale every heading so the largest bbox fits in the inner 80%.

    common_bbox crops every frame to the union of all bboxes, so a spin
    stays centred on one axis (each frame keeps its offset in that box).
    """
    from PIL import Image

    bboxes = []
    for fr in frames:
        bb = opaque_bbox(fr)
        if bb is None:
            raise SystemExit("empty arrow frame")
        bboxes.append(bb)
    if common_bbox:
        union = (
            min(b[0] for b in bboxes),
            max(b[1] for b in bboxes),
            min(b[2] for b in bboxes),
            max(b[3] for b in bboxes),
        )
        bboxes = [union] * len(bboxes)
    max_w = max(x1 - x0 + 1 for x0, x1, _, _ in bboxes)
    max_h = max(y1 - y0 + 1 for _, _, y0, y1 in bboxes)
    margin = int(math.ceil(margin_frac * cell))
    inner = cell - 2 * margin
    scale = min(inner / max_w, inner / max_h)
    out: list[np.ndarray] = []
    for fr, (x0, x1, y0, y1) in zip(frames, bboxes):
        crop = fr[y0 : y1 + 1, x0 : x1 + 1]
        nw = max(1, int(round(crop.shape[1] * scale)))
        nh = max(1, int(round(crop.shape[0] * scale)))
        im = Image.fromarray(
            np.clip(np.round(crop * 255.0), 0, 255).astype(np.uint8), "RGBA"
        )
        im = im.resize((nw, nh), Image.Resampling.LANCZOS)
        cell_im = Image.new("RGBA", (cell, cell), (0, 0, 0, 0))
        ox = (cell - nw) // 2
        oy = (cell - nh) // 2
        cell_im.paste(im, (ox, oy), im)
        arr = np.asarray(cell_im).astype(np.float64) / 255.0
        # LANCZOS can smear a hair of alpha; keep the margin strictly empty.
        tiny = arr[:, :, 3] < (1.0 / 255.0 * 1.5)
        arr[tiny] = 0.0
        out.append(arr)
    return out


def assert_cell_margins(
    frames: list[np.ndarray], cell: int, margin_frac: float = MARGIN_FRAC
) -> None:
    margin = int(math.ceil(margin_frac * cell))
    fails: list[str] = []
    for i, fr in enumerate(frames):
        if fr.shape[0] != cell or fr.shape[1] != cell:
            fails.append(f"{i}: size {fr.shape[:2]}")
            continue
        a = fr[:, :, 3]
        if (
            a[:margin, :].max() > 0
            or a[-margin:, :].max() > 0
            or a[:, :margin].max() > 0
            or a[:, -margin:].max() > 0
        ):
            bb = opaque_bbox(fr, 0.0)
            fails.append(f"{i}: opaque in {margin}px margin bbox={bb}")
        corners = (a[0, 0], a[0, -1], a[-1, 0], a[-1, -1])
        if max(corners) > 0:
            fails.append(f"{i}: corner alpha {corners}")
        inner = a[margin : cell - margin, margin : cell - margin]
        if inner.max() <= 0:
            fails.append(f"{i}: empty inner region")
    if fails:
        raise SystemExit("cell margin check failed:\n  " + "\n  ".join(fails[:16]))
    print(
        f"margin ok: {len(frames)} frames, {margin}px ({margin_frac:.0%}) transparent edge"
    )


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


def checkerboard(h: int, w: int, square: int = 8) -> np.ndarray:
    yy, xx = np.indices((h, w))
    c = ((xx // square) + (yy // square)) % 2
    dark = np.array([0.22, 0.22, 0.24, 1.0])
    lit = np.array([0.40, 0.40, 0.42, 1.0])
    out = np.empty((h, w, 4), dtype=np.float64)
    out[c == 0] = lit
    out[c == 1] = dark
    return out


def composite_rgba(dst: np.ndarray, src: np.ndarray) -> np.ndarray:
    a = src[:, :, 3:4]
    return dst * (1.0 - a) + src * a


def write_preview_png(
    path: Path, frames: list[np.ndarray], labels: list[str] | None = None
) -> None:
    from PIL import Image, ImageDraw, ImageFont

    labels = labels or [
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
    canvas[:, :] = (0.14, 0.14, 0.15, 1.0)
    chk = checkerboard(cell, cell, square=8)
    for i, fi in enumerate(idxs):
        x = pad + i * (cell + pad)
        y = pad
        cell_bg = composite_rgba(chk, frames[fi])
        canvas[y : y + cell, x : x + cell] = cell_bg
        # Hairline so the cell bounds (and any clip) are obvious.
        canvas[y, x : x + cell, :3] = 0.08
        canvas[y + cell - 1, x : x + cell, :3] = 0.08
        canvas[y : y + cell, x, :3] = 0.08
        canvas[y : y + cell, x + cell - 1, :3] = 0.08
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


def build_sheet(out_tga: Path, preview: Path | None, down: bool = False) -> None:
    verts, faces = build_mesh(two_sided=down)
    elevation, light = ELEVATION_DEG, LIGHT
    if down:
        verts = pitch_down(verts)
        elevation, light = DOWN_ELEVATION_DEG, DOWN_LIGHT
    raw: list[np.ndarray] = []
    for i in range(N_FRAMES):
        yaw = i * (2.0 * math.pi / N_FRAMES)
        raw.append(render_yaw(verts, faces, yaw, RENDER_SIZE, elevation, light, down))
        if (i + 1) % 16 == 0:
            print(f"  rendered {i + 1}/{N_FRAMES}", flush=True)
    assert_overscan_not_clipped(raw)
    frames = fit_frames_to_cells(raw, CELL, MARGIN_FRAC, common_bbox=down)
    assert_cell_margins(frames, CELL, MARGIN_FRAC)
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
        labels = None
        if down:
            labels = [f"spin {i * 45}" for i in range(8)]
        write_preview_png(preview, frames, labels)


def main(argv: list[str] | None = None) -> int:
    root = Path(__file__).resolve().parents[1]
    p = argparse.ArgumentParser(description=__doc__.split("\n\n", 1)[0])
    p.add_argument(
        "--out",
        type=Path,
        default=None,
        help="TGA path (default: Textures/Arrow3D.tga, or ArrowDown.tga with --down)",
    )
    p.add_argument(
        "--down",
        action="store_true",
        help="Render the arrival sheet: arrow pointing down, spun about the vertical",
    )
    p.add_argument(
        "--preview",
        type=Path,
        default=None,
        help="Optional PNG of 8 sample headings on a checkerboard",
    )
    args = p.parse_args(argv)
    out = args.out
    if out is None:
        name = "ArrowDown.tga" if args.down else "Arrow3D.tga"
        out = root / "Textures" / name
    build_sheet(out, args.preview, down=args.down)
    return 0


if __name__ == "__main__":
    sys.exit(main())
