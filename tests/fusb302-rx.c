// SPDX-License-Identifier: GPL-2.0+
#include <assert.h>
#include <errno.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "fusb302_reg.h"
typedef uint8_t u8;
typedef uint16_t u16;
typedef unsigned int ktime_t;
struct pd_message { u16 header; u8 payload[28]; };
struct work_struct { void (*run)(struct work_struct *); };
struct delayed_work {
	struct work_struct work;
	bool pending, disabled;
	unsigned delay_us;
};
struct tcpc_dev { int unused; };
struct device { struct fusb302_chip *driver_data; };
struct i2c_client { struct fusb302_chip *chip; };
struct fusb302_chip {
	struct work_struct irq_work;
	struct delayed_work rx_recheck, bc_lvl_handler;
	struct tcpc_dev tcpc_dev;
	bool pd_rx_on, auto_goodcrc;
	bool irq_suspended, irq_while_suspended;
	bool rx_discard, rx_resync, rx_buf_only, rx_start_pending;
	bool intr_togdone, intr_comp_chng, intr_bc_lvl, vbus_present;
	u8 rx_buf[35], rx_len;
	unsigned int rx_rechecks;
	int cc1, cc2;
	struct fusb302_chip *tcpm_port;
	bool unregistered;
};
static u8 fifo[80], regs[256];
static int used, calls, scheduled, busy, fail, on_packet, interrupt_error;
static u16 delivered[20];
#define BIT(n) (1U << (n))
#define GENMASK(h,l) ((0xffU << (l)) & 0xffU)
#define PD_MAX_PAYLOAD 7
#define pd_header_cnt(h) (((h) >> 12) & 7)
#define pd_header_cnt_le(h) pd_header_cnt(h)
#define pd_header_type_le(h) ((h) & 31)
#define PD_CTRL_GOOD_CRC 1
#define TCPC_TX_SUCCESS 0
#define TYPEC_CC_OPEN 0
#define container_of(w,t,m) ((t *)((char *)(w) - offsetof(t, m)))
#define mutex_lock(p) ((void)0)
#define mutex_unlock(p) ((void)0)
#define spin_lock_irqsave(l,f) ((f) = 0)
#define spin_unlock_irqrestore(l,f) ((void)(f))
#define flush_work(w) ((void)0)
#define schedule_work(w) assert(0)
#define i2c_get_clientdata(client) ((client)->chip)
#define disable_irq_wake(irq) ((void)0)
#define free_irq(irq,c) ((void)0)
#define cancel_work_sync(w) ((void)0)
#define cancel_delayed_work_sync(d) ((d)->pending = false)
#define fwnode_handle_put(node) ((void)0)
#define destroy_workqueue(q) ((void)0)
#define fusb302_debugfs_exit(c) ((void)0)
#define enable_irq(p) ((void)0)
#define fusb302_log(...) ((void)0)
#define tcpm_vbus_change(p) assert(0)
#define tcpm_cc_change(p) assert(0)
#define tcpm_pd_hard_reset(p) assert(0)
#define fusb302_handle_togdone(c) (-1)
#define fusb302_pd_reset(c) (-1)
#define fusb302_pd_rx_flush(c) (-1)
#define fusb302_pd_tx_flush(c) 0
#define fusb302_pd_set_interrupts(c,on) interrupt_error
#define INIT_DELAYED_WORK(d,fn) ((d)->work.run = (fn))
#define usecs_to_jiffies(us) (us)
#define msecs_to_jiffies(ms) (assert(0), 0U)
#define mod_delayed_work(q,d,delay) enqueue(d,delay)
static void enqueue(struct delayed_work *d, unsigned delay_us) {
	if (d->disabled)
		return;
	d->pending = true;
	d->delay_us = delay_us;
	scheduled++;
}
static void run_pending(struct delayed_work *d) {
	assert(d->pending && !d->disabled && d->work.run);
	d->pending = false;
	d->work.run(&d->work);
}
static void disable_delayed_work_sync(struct delayed_work *d) {
	d->pending = false;
	d->disabled = true;
}
static void enable_delayed_work(struct delayed_work *d) {
	assert(d->disabled);
	d->disabled = false;
}
static void tcpm_unregister_port(struct fusb302_chip *port) {
	struct delayed_work *rx = &port->rx_recheck;

	/* A late requeue must already be impossible before TCPM goes away. */
	assert(!rx->pending);
	enqueue(rx, 0);
	assert(!rx->pending);
	port->unregistered = true;
}
#define usleep_range(a,b) ((void)0)
#define ktime_us_delta(a,b) ((a)-(b))
#define tcpm_pd_receive(p,m,t) (delivered[calls++] = (m)->header)
#define tcpm_pd_transmit_complete(p,s) do { assert((s)==0); delivered[calls++]=1; } while (0)
#define TCPC_TX_FAILED 1
static ktime_t ktime_get(void) { static unsigned now; return now += 500; }
static u16 get_unaligned_le16(u8 *p) { return p[0] | p[1]<<8; }
static uint32_t get_unaligned_le32(u8 *p) {
	return get_unaligned_le16(p) | ((uint32_t)get_unaligned_le16(p+2)<<16);
}
static uint32_t crc32_le(uint32_t crc, u8 *p, int n) {
	while (n--) {
		crc ^= *p++;
		for (int i=0; i<8; i++)
			crc = (crc>>1) ^ ((crc&1) ? 0xedb88320U : 0);
	}
	return crc;
}
static void packet(u16 h) {
	int n = 2+4*pd_header_cnt(h);
	assert(used+n+5 <= sizeof fifo);
	fifo[used++] = 0xe0;
	u8 *p = fifo+used;
	memset(p, 0, n);
	p[0]=h; p[1]=h>>8;
	uint32_t crc=~crc32_le(~0U,p,n);
	for (int i=0;i<4;i++) p[n+i]=crc>>(8*i);
	used += n+4;
}
static int fusb302_pd_set_auto_goodcrc(struct fusb302_chip *c, bool on) {
	c->auto_goodcrc = on;
	if (on && on_packet) {
		packet(0x13a1);
		regs[FUSB_REG_INTERRUPTB]=on_packet>=2;
	}
	return 0;
}
static int fusb302_i2c_read(struct fusb302_chip *c, u8 addr, u8 *out) {
	if (addr==FUSB_REG_FIFOS) {
		assert(used>0);
		*out=fifo[0];
		memmove(fifo,fifo+1,--used);
		return *out;
	}
	*out=addr==FUSB_REG_STATUS1 ? (used ? 0 : FUSB_REG_STATUS1_RX_EMPTY) : regs[addr];
	regs[addr]=0;
	return *out;
}
static int fusb302_i2c_block_read(struct fusb302_chip *c,u8 addr,u8 n,u8 *out) {
	if (addr==FUSB_REG_STATUS0) {
		assert(n==2);
		out[0]=busy ? FUSB_REG_STATUS0_ACTIVITY : 0;
		out[1]=used ? 0 : FUSB_REG_STATUS1_RX_EMPTY;
	} else {
		assert(addr==FUSB_REG_FIFOS && n<=32 && used>=n);
		if (fail) return -5;
		memcpy(out,fifo,n);
		used-=n;
		memmove(fifo,fifo+n,used);
		if (on_packet==3 && !used) busy=1;
	}
	return n;
}
#define fusb302_irq_work original_irq
#define fusb302_pd_read_message original_read
#include "original.inc"
#undef fusb302_pd_read_message
#undef fusb302_irq_work
#include "rx.inc"
static void irq(struct fusb302_chip *c, bool tx) {
	regs[FUSB_REG_INTERRUPTA]=tx ? FUSB_REG_INTERRUPTA_TX_SUCCESS : 0;
	regs[FUSB_REG_INTERRUPTB]=FUSB_REG_INTERRUPTB_GCRCSENT;
	fusb302_irq_work(&c->irq_work);
}
static void deferred_start(void) {
	struct fusb302_chip c = {};
	struct delayed_work *rx = &c.rx_recheck;
	int before = calls;

	init_rx(&c);
	busy = scheduled = 0;
	on_packet = 3; /* CC becomes busy after the acknowledged startup frame. */
	interrupt_error = -EIO;
	assert(tcpm_set_pd_rx(&c.tcpc_dev, true) == -EIO);
	assert(c.rx_start_pending && !c.auto_goodcrc && !c.pd_rx_on);
	assert(!scheduled && !rx->pending);

	busy = interrupt_error = 0;
	assert(!tcpm_set_pd_rx(&c.tcpc_dev, true));
	assert(c.pd_rx_on && c.auto_goodcrc && calls == before + 2);
	assert(scheduled == 1 && rx->pending && rx->delay_us == 2000);
	packet(0x01a3);
	run_pending(rx);
	assert(rx->pending && scheduled == 2 && used == 7 && calls == before + 2);
	busy = on_packet = 0;
	run_pending(rx);
	assert(!rx->pending && !used && calls == before + 3);
	assert(delivered[before + 2] == 0x01a3);
	puts("PASS startup rollback, deferred scheduling and busy callback retry");
}
static void lifecycle(void) {
	struct fusb302_chip c = {};
	struct device dev = { &c };
	struct i2c_client client = { &c };
	struct delayed_work *rx = &c.rx_recheck;
	int before = calls;

	init_rx(&c);
	assert(!fusb302_pm_suspend(&dev));
	assert(!fusb302_pm_resume(&dev));
	assert(!rx->pending && !rx->disabled);

	assert(!tcpm_set_pd_rx(&c.tcpc_dev, true));
	assert(!rx->pending);
	busy = 1;
	packet(0x01a3);
	irq(&c, false);
	assert(rx->pending && used == 7);
	assert(!fusb302_pm_suspend(&dev));
	assert(c.irq_suspended && !rx->pending);
	enqueue(rx, 0);
	assert(!rx->pending && used == 7 && calls == before);
	busy = 0;
	assert(!fusb302_pm_resume(&dev));
	assert(!c.irq_suspended && rx->pending && !rx->delay_us);
	run_pending(rx);
	assert(!used && !rx->pending && calls == before + 1);
	assert(delivered[before] == 0x01a3);

	busy = 1;
	packet(0x13a1);
	irq(&c, false);
	assert(rx->pending);
	c.tcpm_port = &c;
	fusb302_remove(&client);
	assert(c.unregistered && !rx->pending && calls == before + 1 && used == 11);
	puts("PASS suspended requeue blocked, active-only resume drain, removal quiescent");
}
int main(void) {
	struct fusb302_chip c={};
	regs[FUSB_REG_INTERRUPTA]=FUSB_REG_INTERRUPTA_TX_SUCCESS;
	regs[FUSB_REG_INTERRUPTB]=FUSB_REG_INTERRUPTB_GCRCSENT;
	packet(0x01a1); packet(0x01a3); packet(0x13a1);
	original_irq(&c.irq_work);
	assert(calls==2 && delivered[0]==1 && delivered[1]==0x01a3);
	assert(used==11 && get_unaligned_le16(fifo+1)==0x13a1);
	puts("BASELINE two flags, three frames: caps left unread (11 bytes)");
	used=calls=0;
	packet(0x01a1); packet(0x01a3); packet(0x13a1);
	irq(&c,true);
	assert(!used && calls==3 && delivered[0]==1 && delivered[1]==0x01a3 && delivered[2]==0x13a1);
	irq(&c,false);
	assert(calls==3 && !used);
	packet(0x01a3); fifo[6]^=1; packet(0x73a1);
	irq(&c,false);
	assert(!used && calls==4 && delivered[3]==0x73a1);
	busy=1; packet(0x01a3); c.rx_rechecks=50;
	irq(&c,false);
	assert(!scheduled && !c.rx_rechecks && used==7);
	irq(&c,false);
	assert(scheduled==1 && c.rx_rechecks==1);
	fusb302_pd_rx_reset(&c,true);
	assert(!c.rx_rechecks);
	busy=0; fail=1;
	irq(&c,false);
	assert(used==7 && calls==4 && c.rx_resync);
	fail=0;
	irq(&c,false);
	assert(calls==5 && delivered[4]==0x01a3 && !used);
	packet(0x01a3); fifo[0]=0xc0;
	irq(&c,false);
	assert(calls==5 && !used);
	packet(0x01a3); on_packet=1;
	assert(!fusb302_pd_rx_start(&c) && calls==5 && !used);
	on_packet=2;
	assert(!fusb302_pd_rx_start(&c) && calls==6 && delivered[5]==0x13a1);
	on_packet=3;
	assert(!fusb302_pd_rx_start(&c) && calls==7 && c.rx_start_pending);
	puts("PASS post-enable CC busy deferred without flushing");
	puts("PASS coalesced GoodCRC/Accept/caps, stale flag, CRC recovery, max frame, busy budget/reset, I/O error, SOP only, startup discard/ACK");
	deferred_start();
	lifecycle();
}
