#!/usr/bin/env bash
set -euo pipefail

# Losslessly remuxes video streams and converts audio to uncompressed PCM (16-bit)
# so DaVinci Resolve on Linux can decode audio tracks natively.
#
# Resolve on Linux does not decode AAC audio in .mp4/.mov — imported clips play silent.

if [[ $# -eq 0 ]]; then
  echo "Usage: $(basename "$0") <video1> [video2 ...]"
  exit 1
fi

for input in "$@"; do
  if [[ ! -f "$input" ]]; then
    echo "[skip] Not a file: $input" >&2
    continue
  fi
  output="${input%.*}_resolve.mov"
  echo "==> Converting audio to PCM: $input -> $output"
  ffmpeg -i "$input" -c:v copy -c:a pcm_s16le "$output"
done
