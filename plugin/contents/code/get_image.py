#!/usr/bin/env python3
"""Download every Deep Zoom tile of one catalog image, in the order the wallpaper needs them.

The wallpaper can be zoomed and panned anywhere with the mouse, so the whole image (every level,
full resolution included) is fetched. The order comes from replaying the wallpaper's timeline for
the given screen layout (the same maths as main.qml's viewAt() and tick()):

  1. the small base level (the fallback layer),
  2. the zoom, level by level as each one comes into use,
  3. the tour, in the order the path reaches each part of the image, up to --pan-hours
     (or, with --idle-mode spin, one full turn, in the order each part turns into view),
  4. everything else, coarse levels first, each from the middle outwards.

Run by the wallpaper plugin (detached, one copy per image via flock), or by hand:
  get_image.py TILE_ROOT IMAGE_ID --screens '[[x,y,w,h,dpr],...]' [--zoom-hours 10] [--end-px 2]
               [--pan-speed 3] [--margin 48] [--pan-hours 24] [--workers 6] [--plan-only]
Without --screens it assumes one 1920x1080 screen. Resumable: valid tiles on disk are skipped.
Standard library only, so it runs under plasmashell without the project venv.
"""
import argparse
import hashlib
import itertools
import json
import math
import os
import sys
import time
import urllib.request
from collections import deque
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
CATALOG = os.path.join(HERE, "..", "catalog.json")
UA = "Mozilla/5.0 (X11; Linux x86_64) roman-wallpaper/1.1"
PLAN_VERSION = 2  # bump when the planning maths changes, so finished plans are redone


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


def base_level(e):
    return max(0, top_level(e) - math.ceil(math.log2(max(e["width"], e["height"]) / 1600)))


# ---- the wallpaper's timeline (keep in step with main.qml) ------------------------------------

def clamp(v, a, b):
    return max(a, min(b, v))


class Timeline:
    def __init__(self, e, screens, zoom_hours, end_px, pan_speed, margin):
        self.e, self.screens, self.margin = e, screens, margin
        self.top = top_level(e)
        self.rot = (e.get("rotation", 0) % 360 + 360) % 360
        self.W, self.H = e["width"], e["height"]
        x0 = min(s[0] for s in screens); y0 = min(s[1] for s in screens)
        x1 = max(s[0] + s[2] for s in screens); y1 = max(s[1] + s[3] for s in screens)
        self.canvas = (x0, y0, x1 - x0, y1 - y0)
        self.max_dpr = max([1] + [s[4] for s in screens])
        self.T = max(1, zoom_hours * 3600)
        self.end_px, self.pan_speed = end_px, pan_speed
        self.base = base_level(e)
        self.max_level = self.top - 1   # the timeline itself never needs finer than half resolution

    def to_orig(self, x, y):
        r, W, H = self.rot, self.W, self.H
        if r == 90: return y, H - x
        if r == 180: return W - x, H - y
        if r == 270: return W - y, x
        return x, y

    def view_at(self, t):
        sX0, sY0, sX1, sY1 = self.e["safe"]
        fX, fY = self.e["focus"]
        T = self.T
        cw, ch = self.canvas[2], self.canvas[3]
        aspect = ch / cw
        v0 = min(sX1 - sX0, (sY1 - sY0) / aspect)
        v1 = min(v0, cw * self.end_px * self.max_dpr)
        if t < T:
            p = max(0, t / T)
            vw = v0 * (v1 / v0) ** p
            ox = clamp(fX, sX0 + v0 / 2, sX1 - v0 / 2)
            oy = clamp(fY, sY0 + v0 * aspect / 2, sY1 - v0 * aspect / 2)
            cx = fX - (1 - p) * (fX - ox) / v0 * vw
            cy = fY - (1 - p) * (fY - oy) / v0 * vw
        else:
            tau, tau0 = t - T, 600
            u = tau - tau0 * (1 - math.exp(-tau / tau0))
            vw = v1
            vh = v1 * aspect
            mx, my = (sX0 + sX1) / 2, (sY0 + sY1) / 2
            ax, ay = max(1, (sX1 - sX0 - vw) / 2), max(1, (sY1 - sY0 - vh) / 2)
            speed = self.pan_speed * vw / cw
            wx = math.pi * speed / (2 * math.sqrt(2) * ax)
            wy = math.pi * speed / (2 * math.sqrt(2) * ay) * 1.1180339887
            cx = mx + ax * math.sin(wx * u + math.asin(clamp((fX - mx) / ax, -1, 1)))
            cy = my + ay * math.sin(wy * u + math.asin(clamp((fY - my) / ay, -1, 1)))
        vh = vw * aspect
        cx = clamp(cx, sX0 + vw / 2, sX1 - vw / 2)
        cy = clamp(cy, sY0 + vh / 2, sY1 - vh / 2)
        return cx, cy, vw, vh

    def screen_tiles(self, t):
        """(level, c0, c1, r0, r1) for each screen at time t, as tick() would request them."""
        cx, cy, vw, vh = self.view_at(t)
        cnx, cny, cw, _ = self.canvas
        k = cw / vw
        vox, voy = cx - vw / 2, cy - vh / 2
        m, ts0 = self.margin, self.e.get("tileSize", 256)
        out = []
        for x, y, w, h, dpr in self.screens:
            sx, sy = x - cnx, y - cny
            a = self.to_orig(vox + (sx - m) / k, voy + (sy - m) / k)
            b = self.to_orig(vox + (sx + w + m) / k, voy + (sy + h + m) / k)
            img_per_phys = 1 / (k * dpr)
            level = int(clamp(self.top - math.floor(math.log2(max(1e-6, img_per_phys))), self.base, self.max_level))
            ts = ts0 * 2 ** (self.top - level)
            cols, rows = grid(self.e, level)
            out.append((level,
                        max(0, math.floor(min(a[0], b[0]) / ts)), min(cols - 1, math.floor(max(a[0], b[0]) / ts)),
                        max(0, math.floor(min(a[1], b[1]) / ts)), min(rows - 1, math.floor(max(a[1], b[1]) / ts))))
        return out


    def spin_tiles(self, angle_deg):
        """Like screen_tiles, for spin mode: the widest view that stays inside the circle inscribed in
        the safe frame, centred on it, turned by angle_deg about the image centre (main.qml spinGeom)."""
        sX0, sY0, sX1, sY1 = self.e["safe"]
        cnx, cny, cw, ch = self.canvas
        aspect = ch / cw
        rin = min(sX1 - sX0, sY1 - sY0) / 2
        vw = 2 * rin / math.sqrt(1 + aspect * aspect)
        k = cw / vw
        vox, voy = (sX0 + sX1) / 2 - vw / 2, (sY0 + sY1) / 2 - vw * aspect / 2
        a = -math.radians(angle_deg)
        ca, sa = math.cos(a), math.sin(a)
        px, py = cw / 2, ch / 2                     # the image centre sits at the canvas centre
        m, ts0 = self.margin, self.e.get("tileSize", 256)
        out = []
        for x, y, w, h, dpr in self.screens:
            sx, sy = x - cnx, y - cny
            xs, ys = [], []
            for qx, qy in ((sx - m, sy - m), (sx + w + m, sy - m), (sx - m, sy + h + m), (sx + w + m, sy + h + m)):
                dx, dy = qx - px, qy - py
                rx, ry = vox + (px + dx * ca - dy * sa) / k, voy + (py + dx * sa + dy * ca) / k
                ox, oy = self.to_orig(rx, ry)
                xs.append(ox); ys.append(oy)
            level = int(clamp(self.top - math.floor(math.log2(max(1e-6, 1 / (k * dpr)))), self.base, self.top))
            ts = ts0 * 2 ** (self.top - level)
            cols, rows = grid(self.e, level)
            out.append((level, max(0, math.floor(min(xs) / ts)), min(cols - 1, math.floor(max(xs) / ts)),
                        max(0, math.floor(min(ys) / ts)), min(rows - 1, math.floor(max(ys) / ts))))
        return out


def plan_spin(tl, deg_per_min):
    """{(level, c, r): first second it's needed} over one full turn of spin mode."""
    need = {}
    cols, rows = grid(tl.e, tl.base)
    for r in range(rows):
        for c in range(cols):
            need[(tl.base, c, r)] = -1
    for tenth in range(0, 3600):                    # every 0.1 degree of one turn
        t = tenth / 10 / max(1e-6, deg_per_min) * 60
        for level, c0, c1, r0, r1 in tl.spin_tiles(tenth / 10):
            for r in range(r0, r1 + 1):
                for c in range(c0, c1 + 1):
                    need.setdefault((level, c, r), t)
    return need


def plan(tl, pan_hours):
    """{(level, c, r): first second it's needed}, base level at -1."""
    need = {}
    cols, rows = grid(tl.e, tl.base)
    for r in range(rows):
        for c in range(cols):
            need[(tl.base, c, r)] = -1
    # zoom: the view changes by ~0.4% per 30 s, far less than a tile; the pan moves ~PanSpeed*60
    # logical px per minute, a fraction of a screen, so consecutive samples' rects overlap
    times = [t for t in range(0, int(tl.T), 30)] + [tl.T + t for t in range(0, int(pan_hours * 3600) + 1, 60)]
    last = [None] * len(tl.screens)
    for t in times:
        for i, rect in enumerate(tl.screen_tiles(t)):
            if rect == last[i]:
                continue
            last[i] = rect
            level, c0, c1, r0, r1 = rect
            for r in range(r0, r1 + 1):
                for c in range(c0, c1 + 1):
                    need.setdefault((level, c, r), t)
    return need


# ---- downloading -------------------------------------------------------------------------------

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


def hours(t):
    return "base" if t < 0 else "rest of image" if t == math.inf else f"{t / 3600:.1f} h"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("root")
    ap.add_argument("image_id")
    ap.add_argument("--screens", default="[[0,0,1920,1080,1]]",
                    help="JSON list of [x, y, width, height, devicePixelRatio], logical px")
    ap.add_argument("--zoom-hours", type=float, default=10)
    ap.add_argument("--end-px", type=float, default=2, help="EndImagePxPerPhysicalPx")
    ap.add_argument("--pan-speed", type=float, default=3)
    ap.add_argument("--margin", type=float, default=48, help="blur margin, logical px (BlurRadius + 8)")
    ap.add_argument("--pan-hours", type=float, default=24, help="hours of the tour to put first in the order")
    ap.add_argument("--idle-mode", choices=["zoom", "spin"], default="zoom",
                    help="what the wallpaper does on its own: order the download for that")
    ap.add_argument("--spin-speed", type=float, default=3, help="spin mode: degrees per minute")
    ap.add_argument("--workers", type=int, default=6)
    ap.add_argument("--plan-only", action="store_true", help="print the order's summary, download nothing")
    ap.add_argument("--max-level", type=int, default=None, help=argparse.SUPPRESS)  # old plugin versions
    a = ap.parse_args()

    e = load_entry(a.image_id)
    ext = e.get("format", "jpg")
    screens = [list(map(float, s)) for s in json.loads(a.screens)]
    if not screens:
        screens = [[0, 0, 1920, 1080, 1]]
    key = hashlib.sha1(json.dumps([PLAN_VERSION, e["id"], e["safe"], e["focus"], screens, a.zoom_hours,
                                   a.end_px, a.pan_speed, a.margin, a.pan_hours, a.idle_mode,
                                   a.spin_speed]).encode()).hexdigest()[:16]
    img_dir = os.path.join(a.root, e["id"])
    done_marker = os.path.join(img_dir, ".complete")
    if not a.plan_only and os.path.exists(done_marker) and open(done_marker).read().strip() == key:
        return  # this exact plan already finished

    t0 = time.time()
    tl = Timeline(e, screens, a.zoom_hours, a.end_px, a.pan_speed, a.margin)
    need = plan_spin(tl, a.spin_speed) if a.idle_mode == "spin" else plan(tl, a.pan_hours)
    first = sorted(need, key=lambda k: (need[k], k))
    total = sum(grid(e, L)[0] * grid(e, L)[1] for L in range(0, tl.top + 1))

    def rest():   # everything else, a level at a time (so only one level's list is ever in memory)
        for L in range(0, tl.top + 1):
            cols, rows = grid(e, L)
            yield from sorted(((L, c, r) for r in range(rows) for c in range(cols) if (L, c, r) not in need),
                              key=lambda k: (k[1] - cols / 2) ** 2 + (k[2] - rows / 2) ** 2)

    print(f"{time.strftime('%F %T')} {e['id']} ({e['title']}) plan {key}: all {total} tiles of levels "
          f"0-{tl.top}, the {len(first)} the timeline shows first; planned in {time.time() - t0:.1f} s", flush=True)

    if a.plan_only:
        return

    os.makedirs(img_dir, exist_ok=True)
    total_new, failed, step = 0, 0, max(1, total // 20)
    # Only a small window of downloads is queued at once (queuing all ~200k futures took ~500 MB);
    # they still run in order, earliest-needed first.
    window, limit = deque(), a.workers * 4

    def finish():
        nonlocal total_new, failed
        i, job, f = window.popleft()
        try:
            total_new += f.result()
        except Exception as err:
            failed += 1
            print("FAIL", err, flush=True)
        if i % step == 0 or i == total:
            print(f"{i}/{total} tiles (needed by {hours(need.get(job, math.inf))}), "
                  f"{total_new / 1e6:.0f} MB new, {(time.time() - t0) / 60:.1f} min", flush=True)

    with ThreadPoolExecutor(a.workers) as ex:
        for i, job in enumerate(itertools.chain(first, rest()), 1):
            window.append((i, job, ex.submit(fetch, e, a.root, *job)))
            if len(window) >= limit:
                finish()
        while window:
            finish()
    if not failed:
        with open(done_marker, "w") as f:
            f.write(key + "\n")
    print("DONE" + (f" with {failed} failures (run again to retry)" if failed else ""), flush=True)


if __name__ == "__main__":
    main()
