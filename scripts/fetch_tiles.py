#!/usr/bin/env python3
"""Download the Deep Zoom tiles of NASA Roman's galactic-centre mosaic.

Source viewer: https://www.versa.stsci.edu/deepzoomimage?sourceUrl=https://stsci-opo.org/STScI-01M8S7KHFSSGZG3Y26GBBRKDS8/manifest.dzi
Layout: 97501 x 107819 px, 256 px tiles, 1 px overlap, levels 0-17 (17 = full resolution).

Resumable: tiles already on disk (and ending in a valid JPEG marker) are skipped.
Usage: fetch_tiles.py OUT_DIR [LEVEL ...]    (default levels: 0-14 and 17)
"""
import math
import os
import sys
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed

BASE = "https://stsci-opo.org/STScI-01M8S7KHFSSGZG3Y26GBBRKDS8"
W, H, TILE, MAXL = 97501, 107819, 256, 17
WORKERS = 8
UA = "Mozilla/5.0 (X11; Linux x86_64) roman-wallpaper/1.0"


def level_grid(level):
    s = 2 ** (MAXL - level)
    lw, lh = math.ceil(W / s), math.ceil(H / s)
    return math.ceil(lw / TILE), math.ceil(lh / TILE)


def valid(path):
    try:
        if os.path.getsize(path) < 100:
            return False
        with open(path, "rb") as f:
            head = f.read(2)
            f.seek(-2, os.SEEK_END)
            return head == b"\xff\xd8" and f.read(2) == b"\xff\xd9"
    except OSError:
        return False


def fetch(out, level, c, r):
    path = os.path.join(out, str(level), f"{c}_{r}.jpg")
    if valid(path):
        return 0
    url = f"{BASE}/manifest_files/{level}/{c}_{r}.jpg"
    err = "invalid jpeg"
    for attempt in range(6):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": UA})
            with urllib.request.urlopen(req, timeout=60) as resp:
                data = resp.read()
            tmp = path + ".part"
            with open(tmp, "wb") as f:
                f.write(data)
            os.replace(tmp, path)
            if valid(path):
                return len(data)
        except Exception as e:  # retry with backoff
            err = e
        time.sleep(2 ** attempt)
    raise RuntimeError(f"{url}: {err}")


def main():
    out = sys.argv[1]
    levels = [int(x) for x in sys.argv[2:]] or list(range(0, 15)) + [17]
    jobs = []
    for L in levels:
        os.makedirs(os.path.join(out, str(L)), exist_ok=True)
        cols, rows = level_grid(L)
        jobs += [(L, c, r) for r in range(rows) for c in range(cols)]
    total, done, nbytes, failed = len(jobs), 0, 0, []
    t0 = time.time()
    print(f"{total} tiles across levels {levels}", flush=True)
    with ThreadPoolExecutor(WORKERS) as ex:
        futs = {ex.submit(fetch, out, *j): j for j in jobs}
        for f in as_completed(futs):
            done += 1
            try:
                nbytes += f.result()
            except Exception as e:
                failed.append(futs[f])
                print("FAIL", e, flush=True)
            if done % 2000 == 0 or done == total:
                el = time.time() - t0
                print(f"{done}/{total}  {nbytes/1e9:.2f} GB new  {el/60:.1f} min  "
                      f"eta {(total-done)*el/done/60:.0f} min  failed {len(failed)}", flush=True)
    with open(os.path.join(out, "failed.txt"), "w") as f:
        f.writelines(f"{L}/{c}_{r}\n" for L, c, r in failed)
    print("DONE", "with failures - rerun to retry" if failed else "all tiles valid", flush=True)


if __name__ == "__main__":
    main()
