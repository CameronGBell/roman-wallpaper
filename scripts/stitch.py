#!/usr/bin/env python3
"""Stitch one Deep Zoom level from tiles/ into a single image.

Usage: stitch.py LEVEL OUTPUT   (e.g. 17 out/roman-galactic-center-full.tif)
.tif output is a tiled, pyramidal BigTIFF (JPEG Q92), which opens fast in
GIMP/Krita/vipsdisp and can be cropped with vips. Other extensions are saved as-is.
"""
import math
import os
import sys

import pyvips

W, H, TILE, OVERLAP, MAXL = 97501, 107819, 256, 1, 17
HERE = os.path.dirname(os.path.abspath(__file__))
TILES = os.path.join(HERE, "..", "tiles")


def main():
    level, out = int(sys.argv[1]), sys.argv[2]
    s = 2 ** (MAXL - level)
    lw, lh = math.ceil(W / s), math.ceil(H / s)
    cols, rows = math.ceil(lw / TILE), math.ceil(lh / TILE)
    missing = [f"{c}_{r}" for r in range(rows) for c in range(cols)
               if not os.path.exists(os.path.join(TILES, str(level), f"{c}_{r}.jpg"))]
    if missing:
        sys.exit(f"level {level}: {len(missing)} tiles missing, e.g. {missing[:3]}")

    strips = []
    for r in range(rows):
        h = min(TILE, lh - r * TILE)
        top = OVERLAP if r > 0 else 0
        row = []
        for c in range(cols):
            w = min(TILE, lw - c * TILE)
            left = OVERLAP if c > 0 else 0
            t = pyvips.Image.new_from_file(
                os.path.join(TILES, str(level), f"{c}_{r}.jpg"), access="sequential")
            row.append(t.crop(left, top, w, h))
        strips.append(pyvips.Image.arrayjoin(row, across=cols))
    img = pyvips.Image.arrayjoin(strips, across=1).crop(0, 0, lw, lh)
    assert (img.width, img.height) == (lw, lh), (img.width, img.height, lw, lh)
    print(f"level {level}: {lw} x {lh} from {cols * rows} tiles -> {out}", flush=True)

    if out.endswith(".tif"):
        img.tiffsave(out, bigtiff=True, tile=True, tile_width=512, tile_height=512,
                     pyramid=True, compression="jpeg", Q=92)
    else:
        img.write_to_file(out)


if __name__ == "__main__":
    main()
