#!/usr/bin/env bash
# Build the Debian / Ubuntu packages into dist/:
#   roman-wallpaper_VERSION-1_all.deb        (KDE Plasma 6 wallpaper)
#   roman-wallpaper-gnome_VERSION-1_all.deb  (GNOME Shell extension)
# Usage: scripts/build-deb.sh [GIT_REF]    default HEAD; release.sh passes the release tag.
# Only committed files go in. Needs git, dpkg-deb and glib-compile-schemas (any distro).
set -euo pipefail
REPO="$(cd "$(dirname "$(realpath "$0")")/.." && pwd)"
ref="${1:-HEAD}"
for c in git dpkg-deb glib-compile-schemas; do
    command -v "$c" >/dev/null || { echo "Missing: $c" >&2; exit 1; }
done

work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
git -C "$REPO" archive --prefix=src/ "$ref" | tar -x -C "$work"
src="$work/src"
ver="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["KPlugin"]["Version"])' "$src/plugin/metadata.json")"
mkdir -p "$REPO/dist"

# build PKG STAGE-KIND DEPENDS DESCRIPTION SETUP-COMMAND RELOAD-HINT
build() {
    local pkg="$1" kind="$2" deps="$3" desc="$4" setup="$5" reload="$6"
    local root="$work/$pkg"
    "$src/scripts/stage.sh" "$kind" "$root"
    install -d "$root/DEBIAN"
    cat > "$root/DEBIAN/control" <<EOF
Package: $pkg
Version: $ver-1
Architecture: all
Maintainer: CameronGBell <https://github.com/CameronGBell/roman-wallpaper>
Section: x11
Priority: optional
Homepage: https://github.com/CameronGBell/roman-wallpaper
Installed-Size: $(du -sk --exclude=DEBIAN "$root" | cut -f1)
Depends: $deps
Description: $desc
 NASA Roman Space Telescope first images as one slow deep zoom spanning all
 screens, then a tour or a slow spin. Image tiles download on demand to
 ~/.local/share/roman-wallpaper.
EOF
    cat > "$root/DEBIAN/postinst" <<EOF
#!/bin/sh
set -e
if [ "\$1" = configure ]; then
    if [ -z "\$2" ]; then echo "Run '$setup' as your normal user to turn it on."
    else echo "$reload"; fi
fi
EOF
    chmod 755 "$root/DEBIAN/postinst"
    dpkg-deb --root-owner-group -Zxz --build "$root" "$REPO/dist/${pkg}_${ver}-1_all.deb" >/dev/null
    echo "$REPO/dist/${pkg}_${ver}-1_all.deb"
}

build roman-wallpaper plasma \
    "plasma-workspace (>= 4:6.0), kpackagetool6, libkf6config-bin, qdbus-qt6, python3, util-linux, dbus-bin, procps" \
    "KDE Plasma 6 wallpaper: NASA Roman first images as a slow deep zoom" \
    "roman-wallpaper-setup --apply" \
    "Log out and in (or: systemctl --user restart plasma-plasmashell) to load the new version."

build roman-wallpaper-gnome gnome \
    "gnome-shell (>= 48), python3, util-linux, procps, libglib2.0-bin" \
    "GNOME Shell extension: NASA Roman first images as a slow deep zoom" \
    "roman-wallpaper-gnome-setup" \
    "Log out and in to load the new version of the Roman wallpaper extension."
