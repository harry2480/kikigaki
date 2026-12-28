#!/usr/bin/env bash
# 組み立てた .app を起動し、メニューバーにだけ現れて窓が開かないことを確かめる。
set -euo pipefail
cd "$(dirname "$0")/.."

open -n "$PWD/.build/Kikigaki.app"
trap 'pkill -f "$PWD/.build/Kikigaki.app/Contents/MacOS/Kikigaki" || true' EXIT
swift scripts/window-check.swift
