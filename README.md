# Roman first-images wallpaper

A live wallpaper for KDE Plasma 6 and GNOME Shell built from the six Deep Zoom images on NASA's [Roman first images](https://science.nasa.gov/mission/roman-space-telescope/first-images/) page: Milky Way Core, Orion Nebula, Large Magellanic Cloud Core, Carina Nebula Complex, Abell 3128 and Fornax A. Credits are in [SOURCES.md](SOURCES.md).

The picture spans all screens, and each screen shows its own slice. From login it zooms in over 10 hours, from the whole image down to 2 image pixels per screen pixel. The zoom is exponential, so the speed feels constant. Then it pans slowly along a path that takes days to tour the whole image. The Milky Way Core is rotated 90° to suit wide screens.

## Controls

These work on the empty desktop, and every screen moves together:

| Input | What it does |
|---|---|
| Scroll (wheel or touchpad) | Zoom in or out around the pointer |
| Touchpad pinch | Zoom |
| Left drag | Pan |
| Shift or Ctrl + left drag | Draw the selection rectangle, as normal |
| Space | Freeze every screen. Press again to carry on |

Five seconds after you stop, it carries on from your view: it keeps zooming towards the middle of the main screen, or tours from there if it's already fully zoomed. Set "Resume after scrolling or dragging" to 0 to hold your view until the next unlock. Widgets, right-click, middle-click and press-and-hold behave as normal.

"Desktop controls" in the settings changes the drag button and the key held with it, whether scrolling zooms and with which key, and the freeze key. Right-drag needs a held key, because a plain right click opens the desktop menu.

## How it behaves

**Picking an image:** click a thumbnail in the settings. Every screen switches and the zoom restarts. If the image isn't downloaded yet, it fetches in the background and tiles stream straight from NASA until they arrive.

**Downloads:** the whole image downloads, every level down to full resolution, since you can zoom anywhere. Tiles come in the order the timeline will show them, and only the selected image downloads. Picking another pauses the others until you pick them again. Tiles go to `~/.local/share/roman-wallpaper/tiles`, shared by both desktops.

**When idle:** "Zoom in, then tour" (the default), "Spin" or "Keep still". Spin turns the picture slowly (3°/min) about the image centre, zoomed so no border shows. Keep still stops the picture where it is. You can still scroll and drag in every mode.

**Zoom length:** "Zoom in over" goes from 30 minutes to a week. Changing it moves the current position along the zoom to match.

**Locking:** locking pauses the wallpaper, and unlocking replays the launch reveal. The lock screen keeps its own wallpaper. With "Save position when locked or logged out" on (the default), unlocking, logging in and restarting the desktop all carry on from the view you left. Turn it off and tick "Restart zoom after unlocking" to start the zoom over each time.

**Screens coming and going:** a new screen, or one waking up, extends the picture. The other screens keep showing exactly what they showed.

**Pausing:** a fullscreen window on the main screen freezes every screen and pauses the download ("Pause during fullscreen or games"). So does SteamVR. Fullscreen on a side screen pauses nothing. With the battery below 20% or the power-saver profile on, it holds still the same way ("Pause when power saver is on or battery is below").

## Install on Arch

With paru, add this to `~/.config/paru/paru.conf`:

```ini
[roman-wallpaper]
Url = https://github.com/CameronGBell/roman-wallpaper
Path = packaging
```

```sh
paru -Syu roman-wallpaper          # Plasma
paru -Syu roman-wallpaper-gnome    # GNOME
```

Or with pacman:

```sh
git clone https://github.com/CameronGBell/roman-wallpaper
cd roman-wallpaper/packaging
makepkg -s
sudo pacman -U roman-wallpaper-[0-9]*.pkg.tar.zst      # Plasma
sudo pacman -U roman-wallpaper-gnome-*.pkg.tar.zst     # GNOME
```

Then turn it on as described for [Plasma](#kde-plasma) or [GNOME](#gnome).

## Install on Debian or Ubuntu

Download the `.deb` for your desktop from the [latest release](https://github.com/CameronGBell/roman-wallpaper/releases/latest), then:

```sh
sudo apt install ./roman-wallpaper_VERSION-1_all.deb          # Plasma
sudo apt install ./roman-wallpaper-gnome_VERSION-1_all.deb    # GNOME
```

Then turn it on as described for [Plasma](#kde-plasma) or [GNOME](#gnome).

## Install from a clone

```sh
./install.sh --apply           # Plasma: install and set it on every desktop
./uninstall.sh [--purge]       # Plasma: remove it and restore your previous wallpapers
gnome/install.sh               # GNOME: install and enable
gnome/uninstall.sh [--purge]   # GNOME: remove it
```

`--purge` also deletes the downloaded tiles. You'll need `python3` and `flock` (util-linux).

## KDE Plasma

Needs Plasma 6. After installing the package, run:

```sh
roman-wallpaper-setup --apply
```

Or pick "Roman Galactic Centre" yourself in right-click the desktop > Configure Desktop and Wallpaper. The settings page is there too. After an upgrade, log out and in, or run `systemctl --user restart plasma-plasmashell`.

The main screen is the one set as main in System Settings > Display.

Settings not on the settings page (`PanSpeed`, `EndImagePxPerPhysicalPx`, `PanDownloadHours`, `RevealSeconds`, `TileFadeMs`, `TileRoot`) are in `plugin/contents/config/main.xml`. Change them with plasmashell scripting, for example `d.currentConfigGroup = ['Wallpaper','roman.galactic','General']; d.writeConfig('PanSpeed', 5)`.

`scripts/package.sh` builds a `.plasmoid` that anyone on Plasma 6 can install with `kpackagetool6 --type Plasma/Wallpaper --install roman.galactic-VERSION.plasmoid`.

## GNOME

Needs GNOME 51. Debian 13 (GNOME 48) and Ubuntu 26.04 (GNOME 50) won't load it yet. After installing the package, run:

```sh
roman-wallpaper-gnome-setup    # then log out and in
gnome-extensions prefs roman-galactic@camerongbell.github.io    # settings
```

GNOME has no wallpaper plugins, so the extension draws over the shell's own wallpaper. Your GNOME wallpaper setting isn't touched, and disabling the extension brings it back. The main screen is GNOME's primary monitor.

The controls work on the empty desktop but not in the overview. A desktop-icons extension (DING) covers the desktop with its own window, so it takes the input instead.

Settings live in GSettings under `org.gnome.shell.extensions.roman-galactic`, with kebab-case names like `zoom-hours`, `idle-mode` and `freeze-key`.

## Development

`./install.sh --link` and `gnome/install.sh --link` symlink the clone instead of copying it. Plasma picks up changes after `systemctl --user restart plasma-plasmashell`, GNOME at the next login. `scripts/apply-wallpaper.sh [HOURS]` points the plugin at `./tiles` and jumps the timeline forward for testing.

To release, commit to `main` and run `./release.sh VERSION`. It sets the version, tags and pushes, builds the `.deb`s with `scripts/build-deb.sh` and creates the GitHub release with them attached. `scripts/stage.sh` lays out the package files for both the PKGBUILD and the `.deb`s. Commits without a release don't reach paru or the release page.

When GNOME updates, test the extension and add the new version to `gnome/roman-galactic@camerongbell.github.io/metadata.json`. GNOME Shell can run headless next to Plasma for testing: `gnome-shell --headless --wayland --no-x11 --virtual-monitor 1920x1080` inside its own `dbus-launch`, with `XDG_DATA_HOME` and `XDG_CONFIG_HOME` pointing at a scratch folder.

`scripts/build_catalog.py` rebuilds the image catalog and thumbnails. `scripts/fetch_tiles.py`, `region.py`, `render_still.py` and `stitch.py` download, crop, render and stitch tiles outside the wallpaper.
