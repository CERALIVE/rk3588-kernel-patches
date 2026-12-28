#!/bin/bash
# Execute the applied driver's teardown against deterministic workqueue events.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src=${1:?applied kernel tree}/drivers/media/platform/synopsys/hdmirx/snps_hdmirx.c
tmp=$(mktemp -d)
trap 'rm -f "$tmp/link.inc" "$tmp/order"; rmdir "$tmp"' EXIT
awk '/^static (void|int) (hdmirx_(disable|enable)_irq|hdmirx_phy_register_write|mainunit_2_int_handler|hdmirx_remove)\(/ {copy=1}
     /^static void hdmirx_phy_config\(/ {phy=1; print "static void run_writes(struct snps_hdmirx_dev *hdmirx_dev) {"}
     phy && /hdmirx_phy_register_write\(/ {call=1}
     call {print; if (/;/) call=0}
     phy && /^}/ {phy=0; print "}"}
     copy {print}
     /^}/ {copy=0}' "$src" > "$tmp/link.inc"
awk -v inc="$tmp/link.inc" '/LINK_FUNCTIONS/ {while ((getline line <inc)>0) print line; next}
     {print}' "$here/fixtures/hdmirx-shutdown.c.in" |
    cc -std=gnu11 -Wall -Wextra -Werror -x c - -o "$tmp/order"
"$tmp/order"
# Linux guarantees non-reentrant execution only on the same workqueue.
awk -v RS=';' '/(queue|mod)_delayed_work.*&hdmirx_dev->delayed_work_hotplug,/ {
         if (!/queue_delayed_work\(system_dfl_wq,[[:space:]]*&hdmirx_dev->delayed_work_hotplug,/) {
             print "hotplug scheduled outside system_dfl_wq:" $0 > "/dev/stderr"
             bad=1
         }
         count++
     }
     END {if (bad || count != 4) exit 1}' "$src"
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
