#!/usr/bin/env bash
# Publish a release that paru picks up: ./release.sh VERSION   (e.g. 1.8)
# Commit your changes on main first. This sets the version in packaging/, commits,
# tags vVERSION, pushes, and creates the GitHub release with the Debian/Ubuntu .debs attached.
set -euo pipefail
cd "$(dirname "$(realpath "$0")")"
ver="${1:-}"
[[ "$ver" =~ ^[0-9]+(\.[0-9]+)+$ ]] || { sed -n 2,4p "$0"; exit 2; }
[[ "$(git branch --show-current)" == main ]] || { echo "Switch to main first" >&2; exit 1; }
git diff --quiet HEAD || { echo "Commit your changes first" >&2; exit 1; }
git fetch -q --tags origin
git merge-base --is-ancestor origin/main HEAD || { echo "GitHub has newer commits: git pull first" >&2; exit 1; }
! git rev-parse -q --verify "refs/tags/v$ver" >/dev/null || { echo "v$ver already exists" >&2; exit 1; }

sed -i "s/^pkgver=.*/pkgver=$ver/; s/^pkgrel=.*/pkgrel=1/" packaging/PKGBUILD
sed -i "s/\"Version\": \".*\"/\"Version\": \"$ver\"/" plugin/metadata.json
sed -i "s/\"version-name\": \".*\"/\"version-name\": \"$ver\"/" gnome/*/metadata.json
(cd packaging && makepkg --printsrcinfo > .SRCINFO)
git add -u
git add packaging/.SRCINFO
git diff --cached --quiet || git commit -qm "Release $ver"
git tag -a "v$ver" -m "Release $ver"
git push --atomic origin main "v$ver"
mapfile -t debs < <(scripts/build-deb.sh "v$ver")
gh release create "v$ver" --verify-tag --title "v$ver" --generate-notes "${debs[@]}"
