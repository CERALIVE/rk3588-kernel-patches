#!/bin/bash
# Exercise probe, last close and controller reset in the applied driver.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src=${1:?applied kernel tree}/drivers/media/platform/synopsys/hdmirx
tmp=$(mktemp -d)
trap 'rm -f "$tmp/driver.inc" "$tmp/registers.inc" "$tmp/lifetime"; rmdir "$tmp"' EXIT
awk '/^#define[[:space:]]/ {print}' "$src/snps_hdmirx.h" > "$tmp/registers.inc"
awk '
/^(static )?(inline )?(void|int|u32) (snps_hdmirx_cec_restore|hdmirx_cec_(start|enable|log_addr|read|write|update_bits)|hdmirx_(enable|register_stream_vdev|release|unregister|probe|remove|readl|writel|update_bits|clear_interrupt|plugin)|pkt_2_int_handler)\(/ {copy=1}
/^static const struct hdmirx_cec_ops hdmirx_cec_ops =/ {copy=1}
copy {print}
/^}/ {copy=0}
' "$src/snps_hdmirx_cec.c" "$src/snps_hdmirx.c" > "$tmp/driver.inc"
cc -std=gnu11 -Wall -Wextra -Werror -I"$tmp" -I"$src" -x c \
	"$here/fixtures/hdmirx-lifetime.c.in" -o "$tmp/lifetime"
"$tmp/lifetime"
