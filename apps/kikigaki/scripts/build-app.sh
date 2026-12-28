#!/usr/bin/env bash
# Kikigaki.app を .build/Kikigaki.app に組み立てる。macOSで実行する。
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product Kikigaki
bin="$(swift build -c release --show-bin-path)"

app=".build/Kikigaki.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
cp "$bin/Kikigaki" "$app/Contents/MacOS/Kikigaki"

plutil -lint "$app/Contents/Info.plist"
# 手元で使うための署名。署名が変わると、マイクの許可を求め直されることがある
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "組み立てました: $PWD/$app"
