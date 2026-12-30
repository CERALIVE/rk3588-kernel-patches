#!/bin/sh
# Run against snps_hdmirx.c after applying the production series.
set -eu
src=${1:?supply the applied snps_hdmirx.c}
tmp=$(mktemp -d)
trap 'rm -f "$tmp/test"; rmdir "$tmp"' EXIT
{
cat <<'C'
#include <errno.h>
#include <stdbool.h>
#include <stdio.h>
struct work_struct { int unused; };
struct snps_hdmirx_dev {
	bool plugged, waiting_for_signal, edid_blocks_written;
	unsigned link_retries;
};
static bool power, dma, locked;
static int status, delay, masks, errors, timer_error, phy_error;
#define container_of(ptr, type, ...) ((type *)(ptr))
#define mutex_lock(...)
#define mutex_unlock(...)
#define v4l2_dbg(...)
#define tx_5v_power_present(rx) power
#define hdmirx_interrupts_setup(...)
#define hdmirx_audio_link(...)
#define hdmirx_reset_dma(...)
#define hdmirx_tmds_clk_ratio_config(...)
#define hdmirx_writel(...) (++masks)
#define hdmirx_pulse_axi(rx) 0
#define hdmirx_submodule_init(rx) timer_error
#define hdmirx_update_bits(...)
#define hdmirx_phy_config(rx) phy_error
#define hdmirx_wait_signal_lock(rx) status
#define hdmirx_dma_config(rx) (dma = true)
#define signal_not_lock(rx) (!locked)
#define hdmirx_plugout(rx) ((rx)->plugged = (rx)->waiting_for_signal = false)
#define msecs_to_jiffies(ms) (ms)
#define queue_delayed_work(wq, work, ms) (delay = (ms))
C
awk '/^#define HDMIRX_LINK_RETRIES/ {print}
     /^static void hdmirx_(retry_link|arm_signal|delayed_work_res_change)\(.*[^;]$/ {emit=1}
     emit {print}
     /^}/ {emit=0}' "$src"
cat <<'C'
#define check(cond) do { if (!(cond)) { fprintf(stderr, "%d: %s\n", __LINE__, #cond); errors++; } } while (0)
static void acquire(struct snps_hdmirx_dev *rx, int result)
{
	rx->plugged = true; /* Successful setup before the next lock attempt. */
	status = result;
	delay = masks = 0;
	dma = false;
	hdmirx_delayed_work_res_change((struct work_struct *)rx);
}
int main(void)
{
	struct snps_hdmirx_dev rx = { .edid_blocks_written = true };

	power = true;
	for (int i = 0; i < 2; i++) {
		acquire(&rx, -ENOLINK);
		check(delay == 200 && !dma);
	}
	acquire(&rx, -ENOLINK);
	check(rx.plugged && rx.waiting_for_signal && masks == 2 && !delay);
	check(rx.link_retries == 0);
	/* The late source drops during acquisition, then stabilizes. */
	acquire(&rx, -ENOLCK);
	check(delay == 200 && !dma);
	acquire(&rx, -ENOLCK);
	check(delay == 200 && !dma);
	acquire(&rx, -ENOLCK);
	check(rx.plugged && rx.waiting_for_signal && masks == 2 && !delay);
	acquire(&rx, 0);
	check(dma && !rx.waiting_for_signal && !rx.link_retries);

	/* Lock rose between clearing the interrupts and starting to listen. */
	rx.link_retries = HDMIRX_LINK_RETRIES;
	locked = true;
	acquire(&rx, -ENOLINK);
	check(rx.plugged && rx.waiting_for_signal && masks == 2 && !dma);
	check(!rx.link_retries && delay == 50);
	/* A still-high level must not turn the one-shot check into polling. */
	delay = 0;
	hdmirx_arm_signal(&rx);
	check(!delay && !dma && rx.waiting_for_signal);
	acquire(&rx, 0);
	check(dma && !rx.waiting_for_signal && !rx.link_retries && !delay);
	locked = false;

	/* Timer and PHY errors cannot use the lock interrupts. */
	for (int i = 0; i < 2; i++) {
		rx.link_retries = 0;
		timer_error = i == 0;
		phy_error = i == 1;
		for (int attempt = 0; attempt < 3; attempt++) {
			acquire(&rx, 0);
			check(!rx.plugged && !masks && !dma);
			check(delay == (attempt < 2 ? 200 : 0));
		}
	}
	timer_error = phy_error = 0;
	acquire(&rx, -EIO);
	check(!rx.plugged && !delay && !masks && !dma);
	power = false;
	acquire(&rx, -ENOLCK);
	check(!delay && !masks && !dma);
	return errors != 0;
}
C
} | cc -std=c11 -Wall -Werror -x c - -o "$tmp/test"
"$tmp/test"
