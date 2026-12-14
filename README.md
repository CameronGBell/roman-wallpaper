# Roman first-images wallpaper

A KDE Plasma 6 wallpaper plugin (`roman.galactic`) for the six Deep Zoom images on NASA's
[Roman first images](https://science.nasa.gov/mission/roman-space-telescope/first-images/) page:
Milky Way Core (10.5 gigapixels, shown rotated 90 deg), Orion Nebula, Large Magellanic Cloud Core,
Carina Nebula Complex, Abell 3128 and Fornax A. Credits in [SOURCES.md](SOURCES.md).

## Install and update with paru (Arch)

Add both repos to `~/.config/paru/paru.conf` (if that file is new, start it with
`Include = /etc/paru.conf`, because it replaces the system one):

```ini
[plasma-theme]
Url = https://github.com/CameronGBell/Plasma-Theme
Path = packaging
SkipReview

[roman-wallpaper]
Url = https://github.com/CameronGBell/roman-wallpaper
Path = packaging
SkipReview
```

The repos are private, so git needs access once per machine: `gh auth login && gh auth setup-git`. Then:

```sh
paru -Syu roman-wallpaper   # updates the system too; plain -S can't see a newly added repo
roman-wallpaper-setup --apply    # use it on every desktop
```

After that a normal `paru` (or `paru -Syu`) updates it whenever there's a new release; `paru -Sua` skips it. A copy or link in
`~/.local/share/plasma/wallpapers` hides the packaged plugin; `roman-wallpaper-setup` removes it. The login
screen (`login/install.sh`) isn't packaged.

**Releasing:** commit to `main`, then `./release.sh VERSION`. It sets the version in `packaging/`, tags
`vVERSION`, pushes and creates the GitHub release. Commits without a release don't reach paru.

## Install from a clone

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

**What gets downloaded:** the whole image, every level including full resolution, since the mouse can
zoom and pan anywhere. The order follows the timeline for the connected screens: the small fallback
level, then the zoom level by level, then the tour for `PanDownloadHours` (24 h) in the order the path
reaches it, then everything else (coarse levels first, middle outwards). Tiles not on disk yet stream
from NASA. It re-orders when the screen layout changes.
In spin mode the order follows one full turn instead: each tile as it first turns into view.
Only the selected image downloads: picking another stops the others' downloads, which carry on
from where they stopped when their image is picked again.
`get_image.py TILE_ROOT ID --screens '[[x,y,w,h,dpr],...]' --plan-only` prints the summary.

**Zoom length:** set "Zoom in over" on the settings page (30 min to a week, in half hours). It's copied
to every screen; the current position along the zoom jumps to match the new length.

**Lock screen (this machine):** a still of Orion, `~/.local/share/wallpapers/roman-orion.jpg`, made with
`.venv/bin/python scripts/render_still.py IMAGE_ID LEVEL OUT.jpg` (one level, cropped to the safe frame)
and set as the plain image lock screen wallpaper. The previous settings are in
`~/.config/kscreenlockerrc.before-roman-orion`.

**Lock screen (live, optional):** with `--lockscreen` the lock screen runs the same plugin. Each desktop copies the image,
its clock (login time) and the timeline settings into `kscreenlockerrc`, so the lock screen spans the
screens and shows the same moment. It only reads tiles already on disk. Test without locking:
`/usr/lib/kscreenlocker_greet --testing`.

**After unlock:** locking pauses the desktop (black under the lock screen); unlocking replays the
launch reveal and starts the zoom over from the whole image (untick "Start the zoom over each time the
screen is unlocked" to keep the zoom running across locks). The lock screen shows the moment you locked at. A `dbus-monitor` watcher per screen listens for `org.freedesktop.ScreenSaver.ActiveChanged`.

**Carry on where it was** (on by default, "Carry on from where it was"): unlocking carries on from the
view you locked at (the spin holds its angle while locked), and so do logging in and restarting Plasma:
the view (centre, scale, spin angle) is saved in `LastView` just after you zoom or drag, on lock, on pause
and every minute. Each screen keeps a copy and the newest one wins. Untick it to get the
"Start the zoom over each time the screen is unlocked" behaviour back.

**Screens coming and going:** a screen added (or woken from DPMS) extends the picture: every other
screen keeps showing exactly what it showed, at the same scale. The view only moves or zooms out as far
as it must to keep the image's border off the new span.

**Mouse on the empty desktop:** scrolling (wheel or touchpad) zooms around the pointer, a touchpad pinch
zooms, and a left drag pans (Shift or Ctrl drag still draws the selection rectangle).
All screens move together, down to full resolution. A few seconds after the last input ("carry on
after", 5 s; 0 = hold until the next unlock) it carries on from where you left it: if you're at or past
the end zoom it tours from there, otherwise it keeps zooming in at the normal rate towards whatever is
at the centre of the main screen, then tours. Widgets keep their own clicks and wheel; right-click, middle-click and press-and-hold
work as before. This works by inserting `InputOverlay.qml` into the Desktop / Folder View containment.

**Changing the controls:** "Controls on the empty desktop" on the settings page sets the drag button and the key
held with it (`DragButton`, `DragModifier`), whether scrolling zooms and with which key (`ScrollZoom`,
`ScrollModifier`), and the freeze key (`FreezeKey`). Right-drag needs a held key, because a plain right click
opens the desktop menu; dragging with the plain middle button replaces the desktop's own middle click.
With the plain left button free, a left drag draws the selection rectangle.

**When idle:** "Zoom in, then tour" (the default) or "Spin about the image centre": the picture turns
slowly (`SpinDegreesPerMinute`, 3°/min) about the centre of the image, zoomed so no border ever shows.
Scrolling and dragging work in both; in spin mode the turn holds while you interact, then carries on
about the image centre from your view.

**Keep still:** the third "When idle" choice (`KeepStill`) stops the picture where it is, spin angle included.
Scrolling and dragging still work and the view stays where you leave it, also after unlocking, logging in and
restarting Plasma. Nothing is redrawn in between; the download carries on.

**Smoothness and cost:** the view moves every frame while you scroll or drag, and on its own at up to
`IdleFps` (15 or 30). Spin mode only updates as often as the turn is visible (about 12 to 15 a second at
3°/min). Tiles are created a few at a time, and while you zoom a coarser set is loaded (a quarter of the
tiles), with the sharp one following as soon as the mouse rests.

**Freeze one screen:** Space (`FreezeKey`) on the empty desktop freezes that screen's picture (a brief "Frozen" note) while
the others carry on; Space again lets it move, catching up with the rest. Scrolling and dragging are off
on a frozen screen.

**Low power:** with the battery below `LowBatteryPercent` (20%) or the power-saver profile on, every screen
holds still and the download pauses, like the fullscreen pause ("Hold still when the battery is
below ..."). A wireless mouse's battery doesn't count.

**Spin start zoom:** spin mode starts `SpinStartZoom` (1.5x) past the widest view that can turn without
showing the image's edge, so there's room to move rather than being pinned at that limit.

**Games:** while a window is fullscreen on the main screen (the one set as main in KDE's display
settings) every screen freezes and the background download is suspended; both carry on where they stopped (`PauseWhenFullscreen`).
Fullscreen on a side screen pauses nothing.

**SteamVR:** while SteamVR is running (`vrserver`, checked every 5 s) every screen freezes the same way
(`PauseWhenSteamVR`).

**Launch reveal:** tiles load and fade in on a wave spreading out from the centre of all screens
(`RevealSeconds`, `TileFadeMs`). Loads are queued nearest-first, in batches, because Qt's image loader
serves the newest request first and otherwise fills the screen bottom-up.

- The image is rotated 90 deg clockwise and spans the bounding box of all connected screens.
  Each screen shows its own slice, and the plugin adapts to any screen layout or a single screen.
- From login it zooms in over 10 h (exponential, so the speed feels constant), from the widest frame
  inside the mosaic's border to 2 image px per physical px, centred on the galactic core.
  Then it pans slowly (3 logical px/s) on a Lissajous path that tours the whole mosaic over days.
- Tiles are read live from `tiles/` at the detail level each screen needs.

## Login screen

`login/install.sh` puts the Carina Nebula on the Plasma login screen (Plasma Login Manager), one picture
spread across all screens. `login/install.sh IMAGE_ID` uses another image, `--remove` goes back to the
previous wallpaper. It renders the picture, then uses sudo to copy the small `roman.span` wallpaper plugin
(`login/plugin`) to `/usr/share/plasma/wallpapers` and set `WallpaperPluginId` in `/etc/plasmalogin.conf`.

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
ImageId, IdleMode, KeepStill, SpinDegreesPerMinute, ZoomHours, IdleFps, PauseWhenFullscreen, ResetZoomOnUnlock and
ManualHoldSeconds, FreezeKey, DragButton, DragModifier, ScrollZoom, ScrollModifier (all on the settings page), EndImagePxPerPhysicalPx, PanSpeed, PanDownloadHours, RevealSeconds, TileFadeMs, TimeOffsetHours, TileRoot.
