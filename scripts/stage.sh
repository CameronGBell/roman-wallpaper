#!/usr/bin/env bash
# Lay out one package's files under ROOT exactly as they install under /usr.
# Shared by packaging/PKGBUILD (Arch) and scripts/build-deb.sh (Debian, Ubuntu).
# Usage: scripts/stage.sh plasma|gnome ROOT    (stages the source tree this script sits in)
set -euo pipefail
SRC="$(cd "$(dirname "$(realpath "$0")")/.." && pwd)"
what="${1:-}"; root="${2:-}"
[ -n "$root" ] || { sed -n 2,4p "$0"; exit 2; }
UUID=roman-galactic@camerongbell.github.io
share="$root/usr/share/roman-wallpaper"
install -d "$root/usr/bin"

case "$what" in
plasma)
    doc=roman-wallpaper
    install -d "$root/usr/share/plasma/wallpapers"
    cp -r --no-preserve=ownership "$SRC/plugin" "$root/usr/share/plasma/wallpapers/roman.galactic"
    install -Dm755 -t "$share" "$SRC/install.sh" "$SRC/uninstall.sh"
    ln -s /usr/share/roman-wallpaper/install.sh "$root/usr/bin/roman-wallpaper-setup"
    ;;
gnome)
    doc=roman-wallpaper-gnome
    ext="$root/usr/share/gnome-shell/extensions/$UUID"
    install -d "$(dirname "$ext")"
    # -L: the catalog, thumbnails and downloader are links to the Plasma plugin's copies
    cp -rL --no-preserve=ownership "$SRC/gnome/$UUID" "$ext"
    rm -f "$ext/schemas/gschemas.compiled"
    glib-compile-schemas "$ext/schemas"
    install -Dm755 -t "$share/gnome" "$SRC/gnome/install.sh" "$SRC/gnome/uninstall.sh"
    ln -s /usr/share/roman-wallpaper/gnome/install.sh "$root/usr/bin/roman-wallpaper-gnome-setup"
    ;;
*) sed -n 2,4p "$0"; exit 2 ;;
esac

install -Dm644 -t "$root/usr/share/doc/$doc" "$SRC/README.md" "$SRC/SOURCES.md"
find "$root" -name __pycache__ -prune -exec rm -rf {} +
