#!/usr/bin/env bash
# Install the Roman wallpaper plugin (as a symlink to this repo) and set it on every desktop.
# Usage: apply-wallpaper.sh [TIME_OFFSET_HOURS]
#   TIME_OFFSET_HOURS jumps the timeline for testing, e.g. 0 = zoomed out, 10 = fully zoomed in,
#   12 = two hours into the pan. Run with 0 to go back to the real login clock.
# Undo: restore-previous-wallpaper.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
OFFSET="${1:-0}"
DEST="$HOME/.local/share/plasma/wallpapers/roman.galactic"

mkdir -p "$(dirname "$DEST")"
if [ -e "$DEST" ] && [ ! -L "$DEST" ]; then
    echo "$DEST exists and is not our symlink; not touching it" >&2; exit 1
fi
ln -sfn "$HERE/plugin" "$DEST"

# Remember what each desktop used before, once, so restore-previous-wallpaper.sh can put it back.
STATE="$HERE/previous-wallpapers.json"
if [ ! -e "$STATE" ]; then
    qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript \
        "print(JSON.stringify(desktops().map(d => ({id: d.id, plugin: d.wallpaperPlugin}))))" > "$STATE"
    echo "Saved previous wallpapers to $STATE"
fi

qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "
desktops().forEach(d => {
    d.wallpaperPlugin = 'roman.galactic';
    d.currentConfigGroup = ['Wallpaper', 'roman.galactic', 'General'];
    d.writeConfig('TileRoot', '$HERE/tiles');
    d.writeConfig('TimeOffsetHours', $OFFSET);
    d.reloadConfig();
});
"
echo "Roman wallpaper applied (time offset ${OFFSET} h)."
