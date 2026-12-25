#!/usr/bin/env bash
# Builds store packages of the extension: dist/vauleto-link-<version>-chrome.zip
# and dist/vauleto-link-<version>-firefox.zip. The code is identical (one
# manifest serves both browsers); only the file name differs. Tests, docs and
# this script are left out.
#
# The version has one source: `version:` in app/pubspec.yaml (the app's
# version, without the +build number). It is stamped into the packaged
# manifest.json, and into extension/manifest.json too when that has fallen
# behind (so the unpacked extension shows the same version).
set -euo pipefail
cd "$(dirname "$0")"
version=$(sed -n 's/^version: *\([0-9][0-9.]*\).*/\1/p' ../app/pubspec.yaml | head -n1)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "no x.y.z version: in ../app/pubspec.yaml" >&2; exit 1; }
current=$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' manifest.json | head -n1)
if [ "$current" != "$version" ]; then
  sed -i "0,/^\( *\"version\": *\"\)[^\"]*\"/s//\1${version}\"/" manifest.json
  echo "manifest.json version ${current} -> ${version} (from pubspec.yaml)"
fi
[ "$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' manifest.json | head -n1)" = "$version" ] \
  || { echo "could not stamp version ${version} into manifest.json" >&2; exit 1; }

mkdir -p dist
files=(manifest.json background.js clipboard_clear.js offscreen.html offscreen.js popup.html popup.css popup.js
  src/protocol.js src/qr.js icons/icon.svg icons/icon-16.png icons/icon-32.png icons/icon-48.png icons/icon-128.png
  fonts/Outfit-Variable.ttf fonts/OFL.txt)
for f in "${files[@]}"; do [ -f "$f" ] || { echo "missing $f" >&2; exit 1; }; done
for target in chrome firefox; do
  out="dist/vauleto-link-${version}-${target}.zip"
  rm -f "$out"
  # -X: no extra file attributes, so builds are reproducible apart from mtimes.
  zip -q -X "$out" "${files[@]}"
  echo "built $out"
done
