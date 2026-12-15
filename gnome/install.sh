#!/usr/bin/env bash
# Install or upgrade the Roman wallpaper GNOME Shell extension for the current user, and enable it.
# Usage: ./install.sh [--link]
# Installed as a package (roman-wallpaper-gnome), this is `roman-wallpaper-gnome-setup` (no --link there):
# it removes any per-user copy, which would hide the packaged one, and enables the extension.
#   --link   symlink ~/.local/share/gnome-shell/extensions/UUID to ./UUID instead of copying it
#            (development: edits load at the next login)
# Needs GNOME Shell 48 or later, python3, flock (util-linux). Tiles download to ~/.local/share/roman-wallpaper/tiles.
set -euo pipefail
HERE="$(cd "$(dirname "$(realpath "$0")")" && pwd)"
UUID=roman-galactic@camerongbell.github.io
SYSTEM=/usr/share/gnome-shell/extensions/$UUID     # where the package puts it
DEST="${XDG_DATA_HOME:-$HOME/.local/share}/gnome-shell/extensions/$UUID"
LINK=0
for a in "$@"; do
    case "$a" in
        --link) LINK=1 ;;
        -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
        *) echo "unknown option $a" >&2; exit 2 ;;
    esac
done

missing=()
for c in gnome-extensions glib-compile-schemas python3 flock; do command -v "$c" >/dev/null || missing+=("$c"); done
[ ${#missing[@]} -eq 0 ] || { echo "Missing: ${missing[*]} (needs GNOME Shell)" >&2; exit 1; }

mkdir -p "$(dirname "$DEST")"
if [ "$HERE" = /usr/share/roman-wallpaper/gnome ]; then
    # Run from the package: a per-user copy would hide the packaged extension, so drop it.
    if [ -L "$DEST" ] || [ -e "$DEST" ]; then rm -rf "$DEST"; echo "Removed the per-user copy in $DEST"; fi
    echo "Using the packaged extension in $SYSTEM"
else
    glib-compile-schemas "$HERE/$UUID/schemas"
    if [ "$LINK" = 1 ]; then
        [ -e "$DEST" ] && [ ! -L "$DEST" ] && rm -rf "$DEST"
        ln -sfn "$HERE/$UUID" "$DEST"
        echo "Linked $DEST -> $HERE/$UUID"
    else
        [ -L "$DEST" ] && { rm "$DEST"; echo "Replaced the development symlink with a copy."; }
        rm -rf "$DEST"
        # -L: the catalog, thumbnails and downloader are links into ../plugin in the repo
        cp -rL "$HERE/$UUID" "$DEST"
        find "$DEST" -name __pycache__ -prune -exec rm -rf {} +
        echo "Copied to $DEST"
    fi
fi

gsettings set org.gnome.shell disable-user-extensions false 2>/dev/null || true
if gnome-extensions enable "$UUID" 2>/dev/null; then
    echo "Enabled. Settings: gnome-extensions prefs $UUID"
else
    # GNOME Shell only notices a newly installed extension at the next login (Wayland)
    cur="$(gsettings get org.gnome.shell enabled-extensions 2>/dev/null || echo '@as []')"
    case "$cur" in *"'$UUID'"*) ;; *)
        if [ "$cur" = "@as []" ]; then new="['$UUID']"; else new="${cur%]}, '$UUID']"; fi
        gsettings set org.gnome.shell enabled-extensions "$new" ;;
    esac
    echo "Installed and marked enabled; log out and back in to start it."
fi
