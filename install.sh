#!/usr/bin/env bash
# Install or upgrade the Roman wallpaper plugin (roman.galactic) for the current user.
# Usage: ./install.sh [--link] [--apply] [--lockscreen]
# Installed with paru, this is `roman-wallpaper-setup` (no --link there).
#   --link   symlink ~/.local/share/plasma/wallpapers/roman.galactic to ./plugin instead of copying it
#            (for development: edits show up after `systemctl --user restart plasma-plasmashell`)
#   --apply  also make it the wallpaper on every desktop (undo with ./uninstall.sh or by picking another)
#   --lockscreen  also make it the lock screen wallpaper, spanning the screens like the desktop and showing
#            the same moment of the zoom (undo: ./uninstall.sh, or System Settings > Screen Locking)
# Needs Plasma 6, python3, flock (util-linux). Tiles download to ~/.local/share/roman-wallpaper/tiles.
set -euo pipefail
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
SYSTEM=/usr/share/plasma/wallpapers/roman.galactic   # where the Arch package puts the plugin
ID=roman.galactic
DEST="${XDG_DATA_HOME:-$HOME/.local/share}/plasma/wallpapers/$ID"
LINK=0; APPLY=0; LOCK=0
for a in "$@"; do
    case "$a" in
        --link) LINK=1 ;;
        --apply) APPLY=1 ;;
        --lockscreen) LOCK=1 ;;
        -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
        *) echo "unknown option $a" >&2; exit 2 ;;
    esac
done

missing=()
for c in kpackagetool6 python3 flock; do command -v "$c" >/dev/null || missing+=("$c"); done
[ ${#missing[@]} -eq 0 ] || { echo "Missing: ${missing[*]} (needs KDE Plasma 6)" >&2; exit 1; }
QDBUS="$(command -v qdbus6 || command -v qdbus || true)"

mkdir -p "$(dirname "$DEST")"
if [ "$LINK" = 1 ]; then
    if [ -e "$DEST" ] && [ ! -L "$DEST" ]; then
        kpackagetool6 --type Plasma/Wallpaper --remove "$ID" >/dev/null 2>&1 || rm -rf "$DEST"
    fi
    ln -sfn "$HERE/plugin" "$DEST"
    echo "Linked $DEST -> $HERE/plugin"
elif [ "$HERE" = /usr/share/roman-wallpaper ]; then
    # Run from the Arch package: a per-user copy would hide the packaged plugin, so drop it.
    if [ -L "$DEST" ]; then rm "$DEST"
    elif [ -e "$DEST" ]; then kpackagetool6 --type Plasma/Wallpaper --remove "$ID"; fi
    echo "Using the packaged plugin in $SYSTEM"
else
    [ -L "$DEST" ] && { rm "$DEST"; echo "Replaced the development symlink with a copy."; }
    if [ -e "$DEST" ]; then
        kpackagetool6 --type Plasma/Wallpaper --upgrade "$HERE/plugin"
    else
        kpackagetool6 --type Plasma/Wallpaper --install "$HERE/plugin"
    fi
fi

if [ "$APPLY" = 1 ]; then
    [ -n "$QDBUS" ] || { echo "qdbus6 not found; pick the wallpaper in Configure Desktop and Wallpaper" >&2; exit 1; }
    STATE="${XDG_STATE_HOME:-$HOME/.local/state}/roman-wallpaper/previous-wallpapers.json"
    if [ ! -e "$STATE" ]; then
        mkdir -p "$(dirname "$STATE")"
        "$QDBUS" org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript \
            "print(JSON.stringify(desktops().map(d => ({id: d.id, plugin: d.wallpaperPlugin}))))" > "$STATE"
    fi
    "$QDBUS" org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript \
        "desktops().forEach(d => { d.wallpaperPlugin = '$ID'; d.reloadConfig(); });" >/dev/null
    echo "Applied to every desktop. Previous wallpapers saved in $STATE"
fi
if [ "$LOCK" = 1 ]; then
    STATE="${XDG_STATE_HOME:-$HOME/.local/state}/roman-wallpaper/previous-lockscreen-plugin"
    mkdir -p "$(dirname "$STATE")"
    [ -e "$STATE" ] || kreadconfig6 --file kscreenlockerrc --group Greeter --key WallpaperPlugin --default org.kde.image > "$STATE"
    kwriteconfig6 --file kscreenlockerrc --group Greeter --key WallpaperPlugin "$ID"
    echo "Lock screen wallpaper set (previous: $(cat "$STATE")). The desktop copies its image and clock to it;"
    echo "try it safely with: /usr/lib/kscreenlocker_greet --testing"
fi
cat <<MSG
Installed. Pick it in: right-click the desktop > Configure Desktop and Wallpaper > Wallpaper type >
"Roman Galactic Centre". If an older version was already running, restart Plasma to load this one:
  systemctl --user restart plasma-plasmashell
MSG
