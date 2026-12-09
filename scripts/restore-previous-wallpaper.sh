#!/usr/bin/env bash
# Put every desktop back on the wallpaper plugin it used before apply-wallpaper.sh first ran.
# Each plugin's own settings were never changed, so they come back as they were.
set -euo pipefail
STATE="$(cd "$(dirname "$0")/.." && pwd)/previous-wallpapers.json"
[ -e "$STATE" ] || { echo "No saved state at $STATE" >&2; exit 1; }
qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "
const prev = $(cat "$STATE");
desktops().forEach(d => {
    const p = prev.find(x => x.id === d.id);
    if (p) { d.wallpaperPlugin = p.plugin; d.reloadConfig(); }
});
"
echo "Restored previous wallpapers."
