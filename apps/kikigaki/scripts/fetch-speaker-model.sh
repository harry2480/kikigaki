#!/usr/bin/env bash
# 話者の識別のモデル(約21MB)を取得し、指定したフォルダの下の speaker-diarization に置く。
# 使い方: scripts/fetch-speaker-model.sh ~/Kikigaki/models
set -euo pipefail

if [ $# -ne 1 ]; then
  echo "使い方: $0 モデルを置くフォルダ" >&2
  exit 1
fi
# FluidAudio 0.18.8 が求める版。違う版を置くと、アプリはモデルが無いとみなす
revision=df2625ac79a7ac6b65ad868fee6d80f320da4232
base="https://huggingface.co/FluidInference/speaker-diarization-coreml/resolve/$revision"
target="$1/speaker-diarization"
if [ -e "$target" ]; then
  echo "すでにあります: $target"
  exit 0
fi

mkdir -p "$1"
# 途中で切れたものを使わないよう、すべてそろってから名前を付ける
work="$(mktemp -d "$1/.speaker-diarization.XXXXXX")"
trap 'rm -rf "$work"' EXIT
files=(plda-parameters.json)
for model in Segmentation FBank Embedding PldaRho; do
  for file in model.mil coremldata.bin metadata.json weights/weight.bin analytics/coremldata.bin; do
    files+=("$model.mlmodelc/$file")
  done
done
for file in "${files[@]}"; do
  curl -fsSL --retry 3 --create-dirs -o "$work/$file" "$base/$file"
done
printf '%s' "$revision" >"$work/.fluidaudio-revision"
chmod 755 "$work"
mv "$work" "$target"
echo "取得しました: $target"
