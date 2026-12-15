#!/usr/bin/env bash
# Put a Roman image on the GDM (GNOME) login screen, spread across all screens.
# Usage: ./install.sh [IMAGE_ID]    default: Carina Nebula Complex (ids: ../../plugin/contents/catalog.json)
#        ./install.sh --remove      restore the stock GDM theme
# Run as yourself; it asks for sudo to write /usr/share, /usr/local/lib and /etc/pacman.d/hooks.
set -euo pipefail
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
ROOT="$HERE/../.."
PICDIR=/usr/share/roman-wallpaper-login
LIBDIR=/usr/local/lib/roman-wallpaper
HOOK=/etc/pacman.d/hooks/roman-wallpaper-gdm.hook
GRES=/usr/share/gnome-shell/gnome-shell-theme.gresource

if [[ "${1:-}" == "--remove" ]]; then
    if [[ -f "$GRES.roman-orig" ]]; then
        sudo install -m 644 "$GRES.roman-orig" "$GRES.roman-tmp"
        sudo mv -f "$GRES.roman-tmp" "$GRES"
        sudo rm -f "$GRES.roman-orig"
    else
        echo "No backup at $GRES.roman-orig; leaving the theme as it is (reinstall gnome-shell to restore it)."
    fi
    sudo rm -f "$HOOK"
    sudo rm -rf "$LIBDIR" "$PICDIR"
    echo "Removed; the login screen uses the stock GNOME theme again (after the next log out or reboot)."
    exit 0
fi

ID="${1:-STScI-01M8T3MQVVB82KNJ2RBHKEM0ND}"
PIC="$HERE/picture.jpg"
if [[ ! -f "$PIC" || "$(cat "$HERE/.picture-id" 2>/dev/null)" != "$ID" ]]; then
    tmp="$(mktemp --suffix=.jpg)"; trap 'rm -f "$tmp"' EXIT
    "$ROOT/.venv/bin/python" "$ROOT/scripts/render_still.py" "$ID" 14 "$tmp"
    # trim the ragged black border left at the sides
    magick "$tmp" -shave 48x0 +repage -resize '6540x>' -quality 92 "$PIC"
    echo "$ID" > "$HERE/.picture-id"
fi

sudo install -d -m 755 "$PICDIR" "$LIBDIR" /etc/pacman.d/hooks   # the gdm user can't read home folders
sudo install -m 644 "$PIC" "$PICDIR/picture.jpg"
sudo install -m 755 "$HERE/gdm-patch.sh" "$LIBDIR/gdm-patch.sh"
sudo install -m 644 "$HERE/roman-wallpaper-gdm.hook" "$HOOK"
sudo "$LIBDIR/gdm-patch.sh"
echo "Done. It shows at the next login screen (log out or reboot). A gnome-shell upgrade re-applies it via a pacman hook."
