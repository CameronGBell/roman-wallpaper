#!/usr/bin/env bash
# Put every desktop back on the wallpaper it had before ./install.sh --apply, and remove the plugin.
# Usage: ./uninstall.sh [--purge]    --purge also deletes the downloaded tiles (~/.local/share/roman-wallpaper)
set -euo pipefail
ID=roman.galactic
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
DEST="$DATA/plasma/wallpapers/$ID"
QDBUS="$(command -v qdbus6 || command -v qdbus || true)"
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/roman-wallpaper/previous-wallpapers.json"

if [ -n "$QDBUS" ]; then
    prev='[]'; [ -e "$STATE" ] && prev="$(cat "$STATE")"
    "$QDBUS" org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "
const prev = $prev;
desktops().forEach(d => {
    if (d.wallpaperPlugin !== '$ID') return;
    const p = prev.find(x => x.id === d.id);
    d.wallpaperPlugin = p && p.plugin !== '$ID' ? p.plugin : 'org.kde.image';
    d.reloadConfig();
});" >/dev/null && echo "Desktops switched back."
fi
LOCKSTATE="${XDG_STATE_HOME:-$HOME/.local/state}/roman-wallpaper/previous-lockscreen-plugin"
# left over from older versions, which could be the lock screen wallpaper
if [ "$(kreadconfig6 --file kscreenlockerrc --group Greeter --key WallpaperPlugin 2>/dev/null)" = "$ID" ]; then
    prevlock="$(cat "$LOCKSTATE" 2>/dev/null || echo org.kde.image)"
    [ "$prevlock" = "$ID" ] && prevlock=org.kde.image
    kwriteconfig6 --file kscreenlockerrc --group Greeter --key WallpaperPlugin "$prevlock"
    echo "Lock screen back on $prevlock."
fi
rm -f "$LOCKSTATE"
if [ -L "$DEST" ]; then rm "$DEST"
elif [ -e "$DEST" ]; then kpackagetool6 --type Plasma/Wallpaper --remove "$ID"; fi
rm -f "$STATE"
if [ "${1:-}" = "--purge" ]; then rm -rf "$DATA/roman-wallpaper"; echo "Deleted downloaded tiles."; fi
echo "Removed $ID."
