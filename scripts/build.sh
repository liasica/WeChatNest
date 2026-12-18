#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=${1:-$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)}
if [[ ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo '版本号需要使用三个由点分隔的数字' >&2
  exit 1
fi
mkdir -p .build
stage=$(mktemp -d .build/staging.XXXXXX)
trap 'rm -r "$stage"' EXIT
app="$stage/微信分身.app"
bin="$app/Contents/MacOS/微信分身"
agent="$app/Contents/Library/LaunchAgents"
mkdir -p "$agent" "$(dirname "$bin")"
cp Resources/Info.plist "$app/Contents/"
cp Resources/com.liasica.wxnest.sync.plist "$agent/"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "${GITHUB_RUN_NUMBER:-1}" "$app/Contents/Info.plist"
ditto --norsrc Assets "$app/Contents/Resources"
for arch in arm64 x86_64; do
  echo "正在编译 $arch"
  xcrun swiftc -parse-as-library -swift-version 5 -O -whole-module-optimization \
    -target "${arch}-apple-macosx14.0" Sources/*.swift -o "$stage/$arch"
done
xcrun lipo -create "$stage/arm64" "$stage/x86_64" -output "$bin"
codesign --force --sign - --options runtime "$app"
codesign --verify --deep --strict "$app"
if [[ -e .build/微信分身.app ]]; then rm -r .build/微信分身.app; fi
mv "$app" .build/
echo "已生成 .build/微信分身.app（${version}）"
