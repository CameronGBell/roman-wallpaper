#!/usr/bin/env python3
"""Download one catalog image's Deep Zoom tiles into TILE_ROOT/<id>/<level>/<col>_<row>.<ext>.

Run by the wallpaper plugin when an image is selected (detached, one copy per image via flock),
or by hand:  get_image.py TILE_ROOT IMAGE_ID [--max-level N] [--workers 6]
Levels are fetched coarse to fine, so the picture fills in quickly. Resumable: valid tiles are skipped.
Standard library only, so it runs under plasmashell without the project venv.
"""
import argparse
import json
import math
import os
import sys
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
CATALOG = os.path.join(HERE, "..", "catalog.json")
UA = "Mozilla/5.0 (X11; Linux x86_64) roman-wallpaper/1.0"


def load_entry(image_id):
    with open(CATALOG) as f:
        for e in json.load(f)["images"]:
            if e["id"] == image_id:
                return e
    sys.exit(f"{image_id} is not in {CATALOG}")


def top_level(e):
    return math.ceil(math.log2(max(e["width"], e["height"])))


def grid(e, level):
    s = 2 ** (top_level(e) - level)
    lw, lh = math.ceil(e["width"] / s), math.ceil(e["height"] / s)
    t = e.get("tileSize", 256)
    return math.ceil(lw / t), math.ceil(lh / t)


def valid(path, ext):
    try:
        if os.path.getsize(path) < 64:
            return False
        with open(path, "rb") as f:
            head = f.read(8)
            if ext == "png":
                return head == b"\x89PNG\r\n\x1a\n"
            f.seek(-2, os.SEEK_END)
            return head[:2] == b"\xff\xd8" and f.read(2) == b"\xff\xd9"
    except OSError:
        return False


def fetch(e, root, level, c, r):
    ext = e.get("format", "jpg")
    path = os.path.join(root, e["id"], str(level), f"{c}_{r}.{ext}")
    if valid(path, ext):
        return 0
    os.makedirs(os.path.dirname(path), exist_ok=True)
    url = f"{e['base']}/manifest_files/{level}/{c}_{r}.{ext}"
    err = "invalid image"
    for attempt in range(6):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": UA})
            with urllib.request.urlopen(req, timeout=60) as resp:
                data = resp.read()
            tmp = path + ".part"
            with open(tmp, "wb") as f:
                f.write(data)
            os.replace(tmp, path)
            if valid(path, ext):
                return len(data)
        except Exception as ex:  # retry with backoff
            err = ex
        time.sleep(2 ** attempt)
    raise RuntimeError(f"{url}: {err}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("root")
    ap.add_argument("image_id")
    ap.add_argument("--max-level", type=int, default=None,
                    help="finest level to fetch (default: one below full resolution)")
    ap.add_argument("--workers", type=int, default=6)
    a = ap.parse_args()

    e = load_entry(a.image_id)
    top = top_level(e)
    max_level = min(top, a.max_level if a.max_level is not None else top - 1)
    t0, total_new, failed = time.time(), 0, 0
    for level in range(0, max_level + 1):
        os.makedirs(os.path.join(a.root, e["id"], str(level)), exist_ok=True)
        cols, rows = grid(e, level)
        jobs = [(c, r) for r in range(rows) for c in range(cols)]
        with ThreadPoolExecutor(a.workers) as ex:
            futs = [ex.submit(fetch, e, a.root, level, c, r) for c, r in jobs]
            for f in futs:
                try:
                    total_new += f.result()
                except Exception as err:
                    failed += 1
                    print("FAIL", err, flush=True)
        print(f"{e['id']} level {level}/{max_level}: {len(jobs)} tiles, "
              f"{total_new / 1e6:.0f} MB new, {(time.time() - t0) / 60:.1f} min", flush=True)
    done = os.path.join(a.root, e["id"], f".complete-{max_level}")
    if not failed:
        open(done, "w").close()
    print("DONE" + (f" with {failed} failures (run again to retry)" if failed else ""), flush=True)


if __name__ == "__main__":
    main()
