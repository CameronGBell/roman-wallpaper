#!/usr/bin/env bash
# Patch GNOME Shell's theme resource so the GDM login screen shows the Roman picture.
# Runs as root (installed to /usr/local/lib/roman-wallpaper/ and called by install.sh and a pacman hook).
# Idempotent: always rebuilds from the pristine copy. Env overrides (for testing without root):
#   GRESOURCE, BACKUP, PICTURE_URL
set -euo pipefail
GRESOURCE="${GRESOURCE:-/usr/share/gnome-shell/gnome-shell-theme.gresource}"
BACKUP="${BACKUP:-$GRESOURCE.roman-orig}"
PICTURE_URL="${PICTURE_URL:-file:///usr/share/roman-wallpaper-login/picture.jpg}"
MARK='/* roman-wallpaper */'
PREFIX=/org/gnome/shell/theme
CSS=(gnome-shell-dark.css gnome-shell-light.css gnome-shell-high-contrast.css)

work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
is_patched() { gresource extract "$1" "$PREFIX/gnome-shell-dark.css" | grep -qF "$MARK"; }

# Keep the pristine copy: only when the live file isn't ours (a package upgrade makes it pristine again).
if ! is_patched "$GRESOURCE"; then
    cp -f "$GRESOURCE" "$BACKUP.new"
    mv -f "$BACKUP.new" "$BACKUP"
    echo "Saved pristine resource to $BACKUP"
fi
[[ -f "$BACKUP" ]] || { echo "No pristine backup at $BACKUP" >&2; exit 1; }

src="$work/src"; mkdir -p "$src"
{
    echo '<?xml version="1.0" encoding="UTF-8"?>'
    echo "<gresources><gresource prefix=\"$PREFIX\">"
    while IFS= read -r res; do
        rel="${res#"$PREFIX"/}"
        mkdir -p "$src/$(dirname "$rel")"
        gresource extract "$BACKUP" "$res" > "$src/$rel"
        echo "  <file>$rel</file>"
    done < <(gresource list "$BACKUP")
    echo '</gresource></gresources>'
} > "$work/theme.gresource.xml"

# #lockDialogGroup holds the login dialog on every monitor; the stock rule only sets background-color,
# and .login-dialog only sets text colour, so a later same-specificity rule is enough.
for f in "${CSS[@]}"; do
    cat >> "$src/$f" <<CSSEOF

$MARK
#lockDialogGroup {
  background: #000000 url("$PICTURE_URL");
  background-size: cover;
  background-position: center; }
CSSEOF
done

glib-compile-resources --sourcedir="$src" --target="$work/new.gresource" "$work/theme.gresource.xml"
install -m 644 "$work/new.gresource" "$GRESOURCE.roman-tmp"
mv -f "$GRESOURCE.roman-tmp" "$GRESOURCE"
echo "Patched $GRESOURCE"
