#!/usr/bin/env python3
"""Render one catalog image as a still JPEG (one Deep Zoom level, cropped to the safe frame, rotated
like the wallpaper shows it). Used for the lock screen picture.

Run with the project venv:  .venv/bin/python scripts/render_still.py IMAGE_ID LEVEL OUTPUT.jpg
Missing tiles are fetched from NASA.
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_catalog  # noqa: E402  (stitch_level, catalog paths)
import get_image  # noqa: E402  (imported by build_catalog from plugin/contents/code)


def main():
    image_id, level, out = sys.argv[1], int(sys.argv[2]), sys.argv[3]
    e = get_image.load_entry(image_id)
    img, s = build_catalog.stitch_level(e, level)        # s = full-res px per level px
    rot = e.get("rotation", 0)
    if rot:
        img = img.rotate(rot)
    x0, y0, x1, y1 = (math.ceil(v / s) if i < 2 else math.floor(v / s) for i, v in enumerate(e["safe"]))
    img = img.crop(x0, y0, min(img.width, x1) - x0, min(img.height, y1) - y0)
    img.write_to_file(out, Q=92, strip=True)
    print(f"{out}: {img.width}x{img.height}")


if __name__ == "__main__":
    main()
