#!/bin/bash
# Exercise the applied STOP helper and the actual registered PREPARE callback.
set -euo pipefail
src=${1:?applied kernel tree}/sound/soc/rockchip/rockchip_i2s_tdm.c
tmp=$(mktemp -d)
trap 'rm -f "$tmp/clock.inc" "$tmp/clock"; rmdir "$tmp"' EXIT
awk '/^static (void|int|bool) rockchip_(snd_xfer_clear|i2s_tdm_(prepare|trigger)|rx_(can_wait|try_start|trigger|work))\(/ {copy=1}
     copy {print}
     /^}/ {copy=0}
     /^static const struct snd_soc_dai_ops rockchip_i2s_tdm_dai_ops =/ {
         print "static const struct snd_soc_dai_ops ops = {"; ops=1
     }
     ops && /\.(prepare|trigger)[[:space:]]*=/ {print}
     ops && /^};/ {print; ops=0}' "$src" >"$tmp/clock.inc"
cc -std=gnu11 -Wall -Wextra -Werror -I"$tmp" -x c \
    "$(dirname "$0")/fixtures/i2s-clock-return.c.in" -o "$tmp/clock"
"$tmp/clock"
