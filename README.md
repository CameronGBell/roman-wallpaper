# Roman first-images wallpaper

A KDE Plasma 6 wallpaper plugin (`roman.galactic`) for the six Deep Zoom images on NASA's
[Roman first images](https://science.nasa.gov/mission/roman-space-telescope/first-images/) page:
Milky Way Core (10.5 gigapixels, shown rotated 90 deg), Orion Nebula, Large Magellanic Cloud Core,
Carina Nebula Complex, Abell 3128 and Fornax A. Credits in [SOURCES.md](SOURCES.md).

## Install

```sh
./install.sh --apply        # copy the plugin into Plasma and set it on every desktop
./install.sh --link         # development: symlink ./plugin instead (what this machine uses)
./install.sh --lockscreen   # also use it as the lock screen wallpaper (combine with the above)
./uninstall.sh [--purge]    # restore the previous wallpapers, remove the plugin (--purge: and the tiles)
scripts/package.sh          # build dist/roman.galactic-VERSION.plasmoid to give to someone else
```

Anyone on Plasma 6 can install the `.plasmoid` file with
`kpackagetool6 --type Plasma/Wallpaper --install roman.galactic-1.1.plasmoid`, then pick
"Roman Galactic Centre" in Configure Desktop and Wallpaper. Needs `python3` and `flock` (util-linux).
Tiles go to `~/.local/share/roman-wallpaper/tiles` unless `TileRoot` is set. After upgrading a running copy,
`systemctl --user restart plasma-plasmashell`.

**Picking an image:** right-click the desktop > Configure Desktop and Wallpaper > Roman Galactic Centre.
Click a thumbnail, then Apply. Every screen switches and the zoom restarts. If the image isn't
downloaded yet, `contents/code/get_image.py` starts fetching it in the background (log in
`tiles/<id>/fetch.log`), and tiles stream from NASA until they're on disk.

**What gets downloaded:** only what this screen layout will show. The downloader replays the zoom and
pan for the connected screens and fetches each tile in the order it's first needed: the small fallback
level, then the zoom level by level, then the pan for `PanDownloadHours` (24 h) in the order the path
reaches it. Never-shown levels, the black border and the parts of mid levels the zoom skips are not
fetched; anything the pan reaches later streams from NASA. It re-plans when the screen layout changes.
`get_image.py TILE_ROOT ID --screens '[[x,y,w,h,dpr],...]' --plan-only --prune` shows what a layout
needs and how much already on disk is unused (drop `--plan-only` to delete it).

**Zoom length:** set "Zoom in over" on the settings page (30 min to a week, in half hours). It's copied
to every screen; the current position along the zoom jumps to match the new length.

**Lock screen:** with `--lockscreen` the lock screen runs the same plugin. Each desktop copies the image,
its clock (login time) and the timeline settings into `kscreenlockerrc`, so the lock screen spans the
screens and shows the same moment. It only reads tiles already on disk. Test without locking:
`/usr/lib/kscreenlocker_greet --testing`.

**After unlock:** locking pauses the desktop (black under the lock screen); unlocking replays the
launch reveal and starts the zoom over from the whole image (untick "Start the zoom over each time the
screen is unlocked" to keep the zoom running across locks). The lock screen shows the moment you locked at. A `dbus-monitor` watcher per screen listens for `org.freedesktop.ScreenSaver.ActiveChanged`.

**Mouse on the empty desktop:** the wheel zooms around the pointer, a touchpad two-finger scroll pans,
a touchpad pinch zooms, and a left drag pans (Shift or Ctrl drag still draws the selection rectangle).
All screens move together, down to full resolution (tiles stream from NASA if not downloaded). After
"return to the tour after" (60 s) without input the view glides back to the zoom/tour; 0 holds it until
the next unlock. Widgets keep their own clicks and wheel; right-click, middle-click and press-and-hold
work as before. This works by inserting `InputOverlay.qml` into the Desktop / Folder View containment.

**Launch reveal:** tiles load and fade in on a wave spreading out from the centre of all screens
(`RevealSeconds`, `TileFadeMs`). Loads are queued nearest-first, in batches, because Qt's image loader
serves the newest request first and otherwise fills the screen bottom-up.

- The image is rotated 90 deg clockwise and spans the bounding box of all connected screens.
  Each screen shows its own slice, and the plugin adapts to any screen layout or a single screen.
- From login it zooms in over 10 h (exponential, so the speed feels constant), from the widest frame
  inside the mosaic's border to 2 image px per physical px, centred on the galactic core.
  Then it pans slowly (3 logical px/s) on a Lissajous path that tours the whole mosaic over days.
- A screen blurs (radius 40) while it holds the focused window. The others stay sharp.
- Tiles are read live from `tiles/` at the detail level each screen needs.

## Layout

| Path | What |
|---|---|
| `plugin/` | The wallpaper plugin. `~/.local/share/plasma/wallpapers/roman.galactic` symlinks here |
| `install.sh`, `uninstall.sh` | Install / remove for the current user (see Install) |
| `scripts/package.sh` | Build an installable `.plasmoid` into `dist/` |
| `tiles/<id>/LEVEL/COL_ROW.jpg` | Deep Zoom tiles from STScI, one folder per image |
| `plugin/contents/catalog.json`, `ui/catalog.js` | The image catalog (generated by `scripts/build_catalog.py`) |
| `plugin/contents/code/get_image.py` | Background downloader: plans and fetches just the tiles the timeline shows |
| `scripts/build_catalog.py` | Rebuild the catalog, thumbnails and safe frames (rotation and zoom targets are set at its top) |
| `source/` | The ordinary-sized JPEGs from the NASA article |
| `previews/` | Single-screen 4K renders of the zoom start, midpoint and end (from before the "half zoom" change) |
| `scripts/fetch_tiles.py` | Resumable tile downloader: `fetch_tiles.py tiles [LEVEL ...]` |
| `scripts/region.py` | Render any rotated-space region to an image (fetches missing tiles) |
| `scripts/stitch.py` | Stitch a whole level into one file (`.tif` = pyramidal BigTIFF) |
| `scripts/apply-wallpaper.sh [HOURS]` | Dev: symlink-install, point TileRoot at `./tiles`, apply. HOURS jumps the timeline for testing |
| `scripts/restore-previous-wallpaper.sh` | Put every desktop back on its previous wallpaper plugin |

## Settings

All in `plugin/contents/config/main.xml`. Change one per desktop with plasmashell scripting, e.g.
`d.currentConfigGroup = ['Wallpaper','roman.galactic','General']; d.writeConfig('PanSpeed', 5)`.
ImageId, ZoomHours, ResetZoomOnUnlock and ManualHoldSeconds (also on the settings page), EndImagePxPerPhysicalPx, PanSpeed, PanDownloadHours, BlurRadius, BlurAnimationMs, RevealSeconds, TileFadeMs, TimeOffsetHours, TileRoot.
