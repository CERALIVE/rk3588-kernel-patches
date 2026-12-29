#!/bin/bash
# Compile the actual trigger and RX control against a small register model.
set -euo pipefail
src=${1:?applied kernel tree}/sound/soc/rockchip/rockchip_i2s_tdm.c
tmp=$(mktemp -d)
trap 'rm -f "$tmp/rx.inc" "$tmp/rx"; rmdir "$tmp"' EXIT
awk '/^static (inline )?(void|int) rockchip_(enable_rde|disable_rde|snd_rx_ready|snd_rxctrl|i2s_tdm_trigger)\(/ {copy=1}
     copy {print}
     /^}/ {copy=0}' "$src" >"$tmp/rx.inc"
cc -std=gnu11 -Wall -Wextra -Werror -I"$tmp" -x c \
    "$(dirname "$0")/fixtures/i2s-rx-start.c.in" -o "$tmp/rx"
"$tmp/rx"
