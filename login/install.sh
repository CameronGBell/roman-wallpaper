#!/usr/bin/env bash
# Put a Roman image on the Plasma login screen, spread across all screens.
# Usage: ./install.sh [IMAGE_ID]    default: Carina Nebula Complex (ids: ../plugin/contents/catalog.json)
#        ./install.sh --remove      back to the previous login wallpaper
# Run as yourself; it asks for sudo to write /usr/share and /etc/plasmalogin.conf.
set -euo pipefail
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
DEST=/usr/share/plasma/wallpapers/roman.span     # the login user can't read home folders
CONF=/etc/plasmalogin.conf
key() { sudo kwriteconfig6 --file "$CONF" --group Greeter --key WallpaperPluginId "$@"; }

if [[ "${1:-}" == "--remove" ]]; then
    key --delete
    sudo rm -rf "$DEST"
    echo "Removed; the login screen uses its previous wallpaper again."
    exit 0
fi

ID="${1:-STScI-01M8T3MQVVB82KNJ2RBHKEM0ND}"
PIC="$HERE/plugin/contents/images/picture.jpg"
if [[ ! -f "$PIC" || "$(cat "$HERE/.picture-id" 2>/dev/null)" != "$ID" ]]; then
    mkdir -p "${PIC%/*}"
    tmp="$(mktemp --suffix=.jpg)"; trap 'rm -f "$tmp"' EXIT
    "$HERE/../.venv/bin/python" "$HERE/../scripts/render_still.py" "$ID" 14 "$tmp"
    # trim the ragged black border left at the sides; 1:1 on a 4K screen at 125% in a 5232 px wide layout
    magick "$tmp" -shave 48x0 +repage -resize '6540x>' -quality 92 "$PIC"
    magick identify -format '.pragma library\nvar width = %w, height = %h;\n' "$PIC" > "${PIC%/*}/size.js"
    echo "$ID" > "$HERE/.picture-id"
fi

sudo rm -rf "$DEST"
sudo cp -r --no-preserve=mode,ownership "$HERE/plugin" "$DEST"
sudo chmod -R a+rX "$DEST"
key roman.span
echo "Done. It shows at the next login screen (log out or reboot)."
