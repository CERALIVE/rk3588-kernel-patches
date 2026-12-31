#!/bin/bash
# Exercise STREAMON on the applied tree without a receiver.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tree=${1:?applied kernel tree}
src=$tree/drivers/media/platform/synopsys/hdmirx
tmp=$(mktemp -d)
trap 'rm -f "$tmp/types.inc" "$tmp/start.inc" "$tmp/start"; rmdir "$tmp"' EXIT
{
  awk '/^enum hdmi_(infoframe_type|colorspace|scan_mode|colorimetry|picture_aspect|active_aspect|extended_colorimetry|quantization_range|nups|ycc_quantization_range|content_type) |^struct hdmi_avi_infoframe \{/ {copy=1}
     /^#define HDMI_(AVI_INFOFRAME_SIZE|INFOFRAME_HEADER_SIZE) / {print}
     /^#define HDMI_INFOFRAME_SIZE\(type\)/ {print; getline; print}
     copy {print}
     /^};/ {copy=0}' "$tree/include/linux/hdmi.h"
  awk '/^static u8 hdmi_infoframe_checksum\(|^void hdmi_avi_infoframe_init\(|^static int hdmi_avi_infoframe_unpack\(/ {copy=1}
     copy {print}
     /^}/ {copy=0}' "$tree/drivers/video/hdmi.c"
  awk '/^enum (hdmirx_pix_fmt|ddr_store_fmt) |^struct hdmirx_colorimetry / {copy=1}
     copy {print}
     /^};/ {copy=0}' "$src/snps_hdmirx.c"
  awk '$1 != "#define" {next}
       $2 ~ /^(PKTDEC_AVIIF_(PH2_1|PB3_0|PB7_4)|DEFRAMER_STATUS|OPMODE_STS_MASK)$/
       $2 ~ /^(DMA_CONFIG[1-7]|DMA_STATUS(2|10|11)|HDMIRX_FORMAT_MASK|HDMIRX_TYPE_MASK|DDR_STORE_FORMAT_MASK|MAINUNIT_STATUS|TMDSVALID_STABLE_ST|CMU_STATUS|TMDSQPCLK_LOCKED_ST)$/
       $2 ~ /^(HDMIRX_LOCK|HDMIRX_DMA_EN|LINE_FLAG_NUM_MASK|LINE_FLAG_NUM\(x\)|UPDATE\(x,|CED_DYN_CONTROL|LINE_FLAG_INT_EN|HDMIRX_DMA_IDLE_INT|HDMIRX_LOCK_DISABLE_INT|LAST_FRAME_AXI_UNFINISH_INT_EN|FIFO_OVERFLOW_INT_EN|FIFO_UNDERFLOW_INT_EN|HDMIRX_AXI_ERROR_INT_EN)$/' \
    "$src/snps_hdmirx.h"
} >"$tmp/types.inc"
awk '/^static const struct \{$/ {block=$0 ORS; next}
     block {block=block $0 ORS; if (/^} hdmirx_layouts\[\]/) {printf "%s", block; block=""; copy=1; next}}
     /^static struct hdmirx_colorimetry($| hdmirx_dvi_colorimetry\()/ {copy=1}
     /^static void hdmirx_(read_avi_locked|read_avi_infoframe|set_colorimetry|check_range|range_work)\(/ {copy=1}
     /^static (void|bool|int|u32) hdmirx_(get_pix_fmt|frame_height|get_avi_infoframe|set_fmt|buf_prepare|buf_queue|layout_valid|dma_layout_matches|dma_commit|start_streaming)\(/ {copy=1}
     /^static void return_all_buffers\(/ {copy=1}
     copy {print}
     /^};?$/ {copy=0; block=""}' "$src/snps_hdmirx.c" >"$tmp/start.inc"
cc -std=gnu11 -Wall -Wextra -Werror -O2 -I"$tmp" -x c "$here/fixtures/hdmirx-start.c.in" -o "$tmp/start"
"$tmp/start"
