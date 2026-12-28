#!/usr/bin/env bash
# 組み立てた .app を起動し、次を確かめる。
# - メニューバーに状態と終了の操作が出る
# - 専用の窓が開かない
# - 画面を配り、Macの外からはつながらない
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

for _ in $(seq 60); do
  curl -sf http://127.0.0.1:8787/ >/dev/null && break
  running || { echo "アプリが起動の途中で終わりました"; exit 1; }
  sleep 0.5
done
curl -sf http://127.0.0.1:8787/ | grep -q '<title>Kikigaki</title>'
curl -sf http://127.0.0.1:8787/api/state >/dev/null
echo "画面と状態を返しました"
listening="$(lsof -nP -iTCP:8787 -sTCP:LISTEN | awk 'NR > 1 { print $9 }' | sort -u)"
if [ "$listening" != "127.0.0.1:8787" ]; then
  echo "127.0.0.1以外でも受け付けています: $listening"
  exit 1
fi

osascript scripts/check-menu.applescript

for _ in $(seq 20); do
  running || { echo "終了の操作でアプリが終わりました"; exit 0; }
  sleep 0.5
done
echo "終了の操作をしてもアプリが動いています"
exit 1
