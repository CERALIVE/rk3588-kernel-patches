#!/bin/bash
# Execute the applied driver's teardown against deterministic workqueue events.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src=${1:?applied kernel tree}/drivers/media/platform/synopsys/hdmirx/snps_hdmirx.c
tmp=$(mktemp -d)
trap 'rm -f "$tmp/link.inc" "$tmp/registers.inc" "$tmp/order"; rmdir "$tmp"' EXIT
awk '/^#define[[:space:]]/ {print}' "${src%.c}.h" > "$tmp/registers.inc"
awk '/^#define (HDMIRX_LINK_RETRIES|WAIT_SIGNAL_LOCK_TIME|WAIT_LOCK_STABLE_TIME|NO_LOCK_CFG_RETRY_TIME|EDID_NUM_BLOCKS_MAX|EDID_BLOCK_SIZE)[[:space:]]/ {print}
     /^static (inline )?(__maybe_unused )?(void|bool|int|u32|irqreturn_t) (hdmirx_(writel|readl|update_bits|reset_dma|pulse_axi|hpd_ctrl|clear_interrupt|interrupts_setup|plugout|set_edid|write_edid|phy_register_write|tmds_clk_ratio_config|phy_config|controller_init|submodule_init|scdc_init|arm_signal|hdmi_irq_handler|lock_changed|wait_signal_lock|retry_link|plugin|delayed_work_hotplug|delayed_work_res_change|5v_det_irq_handler|disable_irq|enable_irq|disable|enable|suspend|resume|remove)|process_signal_change|wait_reg_bit_status|signal_not_lock|mainunit_[02]_int_handler|avpunit_[01]_int_handler|pkt_2_int_handler|scdc_int_handler)\(/ {copy=1}
     copy {
         # Kernel callbacks have unused framework parameters.
         sub(/void \*fh,/, "void *fh __attribute__((unused)),")
         sub(/int irq, void \*dev_id/, "int irq __attribute__((unused)), void *dev_id")
         print
         if (/^}/ || /^static .*;$/) copy=0
     }' "$src" > "$tmp/link.inc"
awk -v inc="$tmp/link.inc" '/LINK_FUNCTIONS/ {while ((getline line <inc)>0) print line; next}
     {print}' "$here/fixtures/hdmirx-shutdown.c.in" |
    cc -I"$tmp" -std=gnu11 -Wall -Wextra -Werror -x c - -o "$tmp/order"
"$tmp/order"
# Linux guarantees non-reentrant execution only on the same workqueue.
awk -v RS=';' '/(queue|mod)_delayed_work.*&[[:alnum:]_]+->delayed_work_hotplug,/ {
         if (!/queue_delayed_work\(system_dfl_wq,[[:space:]]*&[[:alnum:]_]+->delayed_work_hotplug,/) {
             print "hotplug scheduled outside system_dfl_wq:" $0 > "/dev/stderr"
             bad=1
         }
     }
     END {if (bad) exit 1}' "$src"
awk '/^static int hdmirx_probe\(/ {probe=1}
     probe && /disable_delayed_work\(&hdmirx_dev->delayed_work_hotplug\);/ {hot=NR}
     probe && /disable_delayed_work\(&hdmirx_dev->delayed_work_res_change\);/ {res=NR}
     probe && /hdmirx_enable_irq\(dev\);/ {first=NR}
     /^}/ {probe=0}
     END {if (!(hot && res && hot<first && res<first)) exit 1}' "$src"
awk '/^static void hdmirx_remove\(/ {remove=1}
     remove && /hdmirx_disable_irq\(dev\);/ {drain=NR}
     remove && /snps_hdmirx_cec_unregister/ {cec=NR}
     remove && /vb2_video_unregister_device/ {video=NR}
     /^}/ {remove=0}
     END {if (!(drain && drain<cec && drain<video)) exit 1}' "$src"
