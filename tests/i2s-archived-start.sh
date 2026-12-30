#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tree=${1:?kernel tree}
tag=${2:?pinned tag}
tmp=$(mktemp -d)
src=sound/soc/rockchip/rockchip_i2s_tdm.c
trap 'rm -f "$tmp/$src"; rmdir "$tmp/sound/soc/rockchip" "$tmp/sound/soc" "$tmp/sound" "$tmp"' EXIT
mkdir -p "$tmp/sound/soc/rockchip"
git -C "$tree" show "$tag:$src" >"$tmp/$src"
git -C "$tmp" apply "$here/../retired/0083-i2s-rx-start.patch"
bash "$here/i2s-rx-start.sh" "$tmp"
