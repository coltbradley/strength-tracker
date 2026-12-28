#!/usr/bin/env bash
# Writes App/Shaders/scene.metal from shaders/scene.wgsl (needs Rust). With
# --check it only says whether the two still match.
#
# The Metal is checked in and compiled on the phone at first use, so neither a
# Mac build nor CI needs Rust or Xcode's separate Metal toolchain.
# scripts/scene-shaders.test.mjs compares the fingerprint in its first lines.
set -euo pipefail
cd "$(dirname "$0")/.."
out=App/Shaders/scene.metal
new=$(mktemp)
trap 'rm -f "$new"' EXIT
{
  echo "// Written by native/scripts/shaders.sh from native/shaders/scene.wgsl. Do not edit."
  echo "// source sha256 $(sha256sum shaders/scene.wgsl 2>/dev/null | cut -d' ' -f1 || shasum -a 256 shaders/scene.wgsl | cut -d' ' -f1)"
  cargo run --quiet --release --locked --manifest-path shaders/Cargo.toml -- shaders/scene.wgsl
} > "$new"
if [ "${1:-}" = "--check" ]; then
  diff -q "$new" "$out" && echo "scene.metal matches its source"
else
  cp "$new" "$out"
  echo "wrote native/$out"
fi
