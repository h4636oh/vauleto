#!/usr/bin/env bash
# Regenerates the site's icons from the extension's icon.svg.
# Run from website/: bash scripts/images.sh
set -euo pipefail
root=..
cp "$root/extension/icons/icon.svg" public/favicon.svg
for s in 180 192 512; do
  magick -background none -density 600 public/favicon.svg -resize ${s}x${s} \
    -gravity center -background '#fcedda' -extent ${s}x${s} "public/icon-$s.png"
done
mv public/icon-180.png public/apple-touch-icon.png
magick -background none -density 300 public/favicon.svg -resize 48x48 public/favicon.png
