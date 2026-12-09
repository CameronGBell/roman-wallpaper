#!/usr/bin/env python3
"""Build plugin/contents/catalog.json and thumbnails from the Roman first-images page.

For each image: read its Deep Zoom manifest, fetch only the small overview levels, make a
thumbnail, and find the largest rectangle inside the mosaic's (often jagged, black) border.
Hand-picked settings (rotation, zoom target) live in IMAGES below; coordinates are in
ROTATED full-resolution pixels. A focus of None means "centre of the safe frame".

Run with the project venv:  .venv/bin/python scripts/build_catalog.py
"""
import json
import math
import os
import re
import sys
import urllib.request

import pyvips

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
PLUGIN = os.path.join(ROOT, "plugin", "contents")
TILES = os.path.join(ROOT, "tiles")
sys.path.insert(0, os.path.join(PLUGIN, "code"))
import get_image  # noqa: E402

PAGE = "https://science.nasa.gov/mission/roman-space-telescope/first-images/"
IMAGES = [
    # id, title, rotation (deg clockwise), focus (rotated full-res px) or None,
    # safe frame override [x0, y0, x1, y1] or None (= detect from the overview)
    ("STScI-01M8S7KHFSSGZG3Y26GBBRKDS8", "Milky Way Core", 90, (40630, 38470), [2300, 5200, 105700, 91500]),
    ("STScI-01M8PTVR3M16AVNEX6S6D1HV45", "Orion Nebula", 0, None, None),
    ("STScI-01M84PD57MCHYM3B4JF4878WPS", "Large Magellanic Cloud Core", 0, (36000, 22000), None),
    ("STScI-01M8T3MQVVB82KNJ2RBHKEM0ND", "Carina Nebula Complex", 0, None, None),
    ("STScI-01M8G3A09A2C9YBP30DJNDAQNK", "Abell 3128 Galaxy Cluster", 0, None, None),
    ("STScI-01M89HW1PJ88FH3T7X9EATNR95", "Fornax A", 0, None, None),
]


def manifest(base):
    req = urllib.request.Request(base + "/manifest.dzi", headers={"User-Agent": get_image.UA})
    xml = urllib.request.urlopen(req, timeout=60).read().decode()
    g = lambda k: re.search(rf'{k}="([^"]+)"', xml).group(1)  # noqa: E731
    return dict(format=g("Format"), overlap=int(g("Overlap")), tileSize=int(g("TileSize")),
                width=int(g("Width")), height=int(g("Height")))


def stitch_level(e, level):
    top = get_image.top_level(e)
    s = 2 ** (top - level)
    lw, lh = math.ceil(e["width"] / s), math.ceil(e["height"] / s)
    cols, rows = get_image.grid(e, level)
    t, ext = e["tileSize"], e["format"]
    strips = []
    for r in range(rows):
        row = []
        for c in range(cols):
            get_image.fetch(e, TILES, level, c, r)
            im = pyvips.Image.new_from_file(os.path.join(TILES, e["id"], str(level), f"{c}_{r}.{ext}"))
            if im.bands == 4:
                im = im.flatten()
            elif im.bands == 1:
                im = im.colourspace("srgb")
            row.append(im.crop(1 if c else 0, 1 if r else 0, min(t, lw - c * t), min(t, lh - r * t)))
        strips.append(pyvips.Image.arrayjoin(row, across=cols))
    return pyvips.Image.arrayjoin(strips, across=1).crop(0, 0, lw, lh), s


def safe_rect(img):
    """Shrink the frame until (almost) no black border pixels remain inside it."""
    mask = (img.colourspace("b-w").cast("float").gaussblur(2) > 2.5).ifthenelse(1, 0).cast("uchar")
    w, h = mask.width, mask.height
    data = bytes(mask.write_to_memory())
    rowsum = lambda y, x0, x1: sum(data[y * w + x0:y * w + x1])  # noqa: E731
    colsum = lambda x, y0, y1: sum(data[y * w + x] for y in range(y0, y1))  # noqa: E731
    x0, y0, x1, y1 = 0, 0, w, h
    while x1 - x0 > 10 and y1 - y0 > 10:
        bad = {
            "t": (x1 - x0) - rowsum(y0, x0, x1), "b": (x1 - x0) - rowsum(y1 - 1, x0, x1),
            "l": (y1 - y0) - colsum(x0, y0, y1), "r": (y1 - y0) - colsum(x1 - 1, y0, y1),
        }
        side, worst = max(bad.items(), key=lambda kv: kv[1] / ((x1 - x0) if kv[0] in "tb" else (y1 - y0)))
        if worst <= 0.002 * ((x1 - x0) if side in "tb" else (y1 - y0)):
            break
        if side == "t": y0 += 1
        elif side == "b": y1 -= 1
        elif side == "l": x0 += 1
        else: x1 -= 1
    return x0, y0, x1, y1


def main():
    os.makedirs(os.path.join(PLUGIN, "thumbs"), exist_ok=True)
    out = []
    for image_id, title, rot, focus, safe in IMAGES:
        base = f"https://stsci-opo.org/{image_id}"
        e = dict(id=image_id, title=title, base=base, rotation=rot, **manifest(base))
        top = get_image.top_level(e)
        level = top - max(0, math.ceil(math.log2(max(e["width"], e["height"]) / 1024)))
        img, s = stitch_level(e, level)
        img = img.rotate(rot) if rot else img
        img.thumbnail_image(480).write_to_file(os.path.join(PLUGIN, "thumbs", image_id + ".jpg"), Q=88)
        img.write_to_file(f"/tmp/claude-1000/s/103472260105/scratchpad/cat-{image_id}.jpg")
        x0, y0, x1, y1 = safe_rect(img)
        pad = 2  # one more overview pixel of safety
        e["safe"] = safe or [(x0 + pad) * s, (y0 + pad) * s, (x1 - pad) * s, (y1 - pad) * s]
        e["focus"] = list(focus) if focus else [(e["safe"][0] + e["safe"][2]) / 2, (e["safe"][1] + e["safe"][3]) / 2]
        e["topLevel"] = top
        e["thumb"] = "thumbs/" + image_id + ".jpg"
        print(f"{title:30s} {e['width']}x{e['height']} rot {rot} top L{top} safe {e['safe']}")
        out.append(e)
    with open(os.path.join(PLUGIN, "catalog.json"), "w") as f:
        json.dump({"source": PAGE, "images": out}, f, indent=2)
    # QML can't read local JSON without an env override, so the plugin imports this copy.
    with open(os.path.join(PLUGIN, "ui", "catalog.js"), "w") as f:
        f.write(".pragma library\n// Generated by scripts/build_catalog.py - do not edit.\n")
        f.write("var images = " + json.dumps(out, indent=2) + ";\n")


if __name__ == "__main__":
    main()
