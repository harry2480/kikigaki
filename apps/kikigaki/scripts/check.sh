#!/usr/bin/env bash
# Swiftのビルド、テスト、書式を確かめる。
set -euo pipefail
cd "$(dirname "$0")/.."

# 宣言していない層をimportするとビルドが失敗するようにする
strict=(--explicit-target-dependency-import-check error)
swift build --build-tests "${strict[@]}"
swift test "${strict[@]}"
swift format lint --strict --recursive Package.swift Sources Tests scripts
