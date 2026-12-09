#!/usr/bin/env bash
# Build dist/roman.galactic-VERSION.plasmoid, a single file anyone on Plasma 6 can install with
#   kpackagetool6 --type Plasma/Wallpaper --install roman.galactic-VERSION.plasmoid
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
VER="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["KPlugin"]["Version"])' "$HERE/plugin/metadata.json")"
OUT="$HERE/dist/roman.galactic-$VER.plasmoid"
mkdir -p "$HERE/dist"; rm -f "$OUT"
(cd "$HERE/plugin" && zip -qr -X "$OUT" . -x '*__pycache__*' '*.pyc')
echo "$OUT"
