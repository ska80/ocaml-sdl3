#!/bin/sh
set -eu
cd "$(dirname "$0")"

for shader in ./*.vert ./*.frag ./*.comp; do
  glslangValidator -V --target-env vulkan1.0 -g0 -I. "$shader" -o "$shader.spv"
  spirv-val --target-env vulkan1.0 "$shader.spv"
done

for name in sky metal portal sparks present; do
  glslangValidator -V --target-env vulkan1.0 -g0 -I. -DBLOOM=1 \
    "$name.frag" -o "${name}_bloom.frag.spv"
  spirv-val --target-env vulkan1.0 "${name}_bloom.frag.spv"
done
