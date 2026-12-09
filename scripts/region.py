#!/usr/bin/env python3
"""Cut a region out of the Deep Zoom pyramid, in ROTATED (90 deg clockwise) coordinates.

The rotated full-resolution image is RW x RH = 107819 x 97501. A region is given as
x, y, w, h in that space, plus the output size; the best pyramid level is picked
automatically and any missing tiles are fetched on the fly (same files fetch_tiles.py writes).
"""
import math
import os
import sys

import pyvips

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fetch_tiles as ft  # noqa: E402

W, H, TILE, MAXL = ft.W, ft.H, ft.TILE, ft.MAXL
RW, RH = H, W  # rotated size
TILES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tiles")


def rot_to_orig(x, y, w, h):
    """Rotated-space rect -> original-space rect (rotation is 90 deg clockwise)."""
    # rotated (x', y') = (H - 1 - y, x)  =>  original x = y', y = H - x' - w'
    return y, H - x - w, h, w


def orig_region(level, x, y, w, h):
    """Original-space rect at `level` coordinates -> pyvips image."""
    s = 2 ** (MAXL - level)
    lw, lh = math.ceil(W / s), math.ceil(H / s)
    x0, y0 = max(0, x), max(0, y)
    x1, y1 = min(lw, x + w), min(lh, y + h)
    c0, c1 = x0 // TILE, (x1 - 1) // TILE
    r0, r1 = y0 // TILE, (y1 - 1) // TILE
    os.makedirs(os.path.join(TILES, str(level)), exist_ok=True)
    strips = []
    for r in range(r0, r1 + 1):
        row = []
        for c in range(c0, c1 + 1):
            ft.fetch(TILES, level, c, r)
            t = pyvips.Image.new_from_file(os.path.join(TILES, str(level), f"{c}_{r}.jpg"))
            tw, th = min(TILE, lw - c * TILE), min(TILE, lh - r * TILE)
            row.append(t.crop(1 if c else 0, 1 if r else 0, tw, th))
        strips.append(pyvips.Image.arrayjoin(row, across=len(row)))
    img = pyvips.Image.arrayjoin(strips, across=1)
    return img.crop(x0 - c0 * TILE, y0 - r0 * TILE, x1 - x0, y1 - y0)


def render(x, y, w, h, out_w, out_h):
    """Rotated-space rect (full-res px) -> rotated image of out_w x out_h."""
    scale = out_w / w
    level = min(MAXL, MAXL - max(0, math.floor(math.log2(1 / scale))))  # level >= needed detail
    s = 2 ** (MAXL - level)
    ox, oy, ow, oh = rot_to_orig(x, y, w, h)
    img = orig_region(level, round(ox / s), round(oy / s), max(1, round(ow / s)), max(1, round(oh / s)))
    img = img.rot90()
    return img.resize(out_w / img.width, vscale=out_h / img.height, kernel="lanczos3")


if __name__ == "__main__":
    x, y, w, h, ow, oh = map(float, sys.argv[1:7])
    render(x, y, w, h, int(ow), int(oh)).write_to_file(sys.argv[7])
