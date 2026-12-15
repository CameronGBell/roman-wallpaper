#!/usr/bin/env bash
# Disable and remove the per-user GNOME extension. Usage: ./uninstall.sh [--purge]
#   --purge also deletes the downloaded tiles (~/.local/share/roman-wallpaper) and the extension's settings
# GNOME's own wallpaper setting was never changed, so it shows again as soon as the extension is off.
set -euo pipefail
UUID=roman-galactic@camerongbell.github.io
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
DEST="$DATA/gnome-shell/extensions/$UUID"
gnome-extensions disable "$UUID" 2>/dev/null && echo "Disabled." || true
if [ -L "$DEST" ] || [ -e "$DEST" ]; then rm -rf "$DEST"; echo "Removed $DEST"; fi
[ -d "/usr/share/gnome-shell/extensions/$UUID" ] && echo "The packaged copy stays: remove the roman-wallpaper-gnome package to remove it."
if [ "${1:-}" = "--purge" ]; then
    pkill -f 'contents/code/get_image.py' 2>/dev/null || true
    rm -rf "$DATA/roman-wallpaper"
    dconf reset -f /org/gnome/shell/extensions/roman-galactic/ 2>/dev/null || true
    echo "Deleted the tiles and settings."
fi
