#!/usr/bin/env bash
# 組み立てた .app を起動し、次を確かめる。
# - メニューバーに状態と終了の操作が出る
# - 専用の窓が開かない
# - 終了の操作でアプリが終わる
# 手元で動かすときは、ターミナルにアクセシビリティの許可が要る。
set -euo pipefail
cd "$(dirname "$0")/.."

executable="$PWD/.build/Kikigaki.app/Contents/MacOS/Kikigaki"
running() { pgrep -f "$executable" >/dev/null; }

if running; then
  echo "すでに起動しています。終了してからやり直してください"
  exit 1
fi
open -n "$PWD/.build/Kikigaki.app"
trap 'pkill -f "$executable" || true' EXIT

osascript scripts/check-menu.applescript

for _ in $(seq 20); do
  running || { echo "終了の操作でアプリが終わりました"; exit 0; }
  sleep 0.5
done
echo "終了の操作をしてもアプリが動いています"
exit 1
