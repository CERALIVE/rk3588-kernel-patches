#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src=${1:?applied kernel tree}/drivers/media/platform/synopsys/hdmirx
dir=$(mktemp -d)
trap 'rm -f "$dir/helpers.inc" "$dir/registers.inc" "$dir/test" "$dir/query.inc" "$dir/query"; rmdir "$dir"' EXIT
awk '/^#define / && $2 ~ /^(DMA_CONFIG[14679]|DMA_STATUS(2|3|10|11)|CMU_TMDSQPCLK_FREQ|PKTDEC_AVIIF_PB7_4|DEFRAMER_STATUS|OPMODE_STS_MASK|MAINUNIT_STATUS|TMDSVALID_STABLE_ST|CMU_STATUS|TMDSQPCLK_LOCKED_ST|HDMIRX_LOCK|HDMIRX_FORMAT_MASK|HDMIRX_COLOR_DEPTH_MASK|HDMIRX_TYPE_MASK|VIC_VAL_MASK|HDMIRX_DMA_EN|ABANDON_EN|LOCK_FRAME_NUM_MASK|HDMIRX_DMA_IDLE_INT|FIFO_OVERFLOW_INT_EN)$/ {print}' \
  "$src/snps_hdmirx.h" >"$dir/registers.inc"
awk '/^#define (DMA_STATUS1|DMA_STATUS13|DMA_CONFIG4|DMA_CONFIG5|LINE_FLAG_INT_EN|HDMIRX_LOCK_DISABLE_INT|LAST_FRAME_AXI_UNFINISH_INT_EN|FIFO_UNDERFLOW_INT_EN|HDMIRX_AXI_ERROR_INT_EN)[[:space:]]/ {print}' \
  "$src/snps_hdmirx.h" >>"$dir/registers.inc"
awk '/^#define (PKT_2_INT_STATUS|PKTDEC_(AVIIF_PH2_1|VSIF_(RCV_IRQ|PH2_1|PB3_0|PB7_4)))[[:space:]]/ {print}' \
  "$src/snps_hdmirx.h" >>"$dir/registers.inc"
awk '/^#define PKTDEC_(ACR_PH2_1|ACR_PB3_0|ACR_PB7_4|AVIIF_PB3_0)[[:space:]]/ {print}' \
  "$src/snps_hdmirx.h" >>"$dir/registers.inc"
awk '/^static void hdmirx_read_avi_infoframe\(/ {copy=1}
     /^static u32 hdmirx_audio_fs\(/ && !/;$/ {print "#define HAS_AUDIO 1"; copy=1}
     copy {print}
     /^}/ {copy=0}' "$src/snps_hdmirx.c" >"$dir/helpers.inc"
awk '/^#define (DMA_STABLE_FRAMES|DMA_LOCK_FRAMES|FILTER_FRAME_CNT)[[:space:]]/ {print}
     /^static (void|bool|u8) hdmirx_(vendor_vic|cea_from_hdmi|dma_restore_lock|clock_matches|htotal_matches|dma_mode_valid|dma_set_vic|dma_qualify)\(/ {copy=1}
     copy {print}
     /^}/ {copy=0}' "$src/snps_hdmirx.c" >>"$dir/helpers.inc"
awk '/^static (void|irqreturn_t) (hdmirx_vb_done|dma_idle_int_handler|hdmirx_dma_irq_handler)\(/ {copy=1}
     copy {print}
     /^}/ {copy=0}' "$src/snps_hdmirx.c" >>"$dir/helpers.inc"
cc -std=gnu11 -O2 -Wall -Wextra -Werror -I"$dir" -x c "$here/fixtures/hdmirx-dma.c.in" -o "$dir/test"
"$dir/test"
awk '/^static (int|void|bool) hdmirx_(get_timings|check_timing_valid|confirm_size|get_detected_timings)\(/ {copy=1}
     copy {print}
     /^}/ {copy=0}' "$src/snps_hdmirx.c" >"$dir/query.inc"
cc -std=gnu11 -O2 -Wall -Wextra -Werror -I"$dir" -x c "$here/fixtures/hdmirx-live-query.c.in" -o "$dir/query"
"$dir/query"
