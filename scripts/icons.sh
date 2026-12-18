#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
temp=$(mktemp -d)
trap 'rm -r "$temp"' EXIT
icon() {
  local src="$1" dest="$2" size scale name side file
  mkdir -p "$temp/App.iconset"
  for size in 16 32 128 256 512; do
    for scale in 1 2; do
      name="icon_${size}x${size}"
      if [ "$scale" = 2 ]; then name="${name}@2x"; fi
      side=$((size * scale))
      file="$temp/App.iconset/$name.png"
      if [[ "$src" == *.png ]]; then
        # 让管理应用的蓝绿色底板占画布宽度的 80%
        magick "$src" -bordercolor none -border '1.1%' -filter Lanczos -resize "${side}x${side}" -strip "$file"
      else
        rsvg-convert -w "$side" -h "$side" -o "$file" "$src"
      fi
    done
  done
  iconutil -c icns -o "$dest" "$temp/App.iconset"
}
icon Artwork/main.png Assets/main.icns
for theme in Artwork/*/; do
  output="Assets/icons/$(basename "$theme")"
  mkdir -p "$output"
  icon "${theme}app.svg" "$output/app.icns"
  rsvg-convert -w 44 -h 36 "${theme}status.svg" | magick - -depth 8 -define png:color-type=4 -define png:compression-level=9 -define png:exclude-chunks=all "$output/status@2x.png"
  test "$(stat -f %z "$output/status@2x.png")" -le 1528
done
