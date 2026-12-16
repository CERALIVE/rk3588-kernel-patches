// SPDX-License-Identifier: GPL-2.0+
#include <assert.h>
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include "fusb302_reg.h"
typedef uint8_t u8;
typedef uint16_t u16;
typedef unsigned int ktime_t;
struct pd_message { u16 header; u8 payload[28]; };
struct work_struct { int unused; };
struct fusb302_chip {
	struct work_struct irq_work;
	bool rx_discard, rx_resync, rx_buf_only, rx_start_pending;
	bool intr_togdone, intr_comp_chng, intr_bc_lvl, vbus_present;
	u8 rx_buf[35], rx_len;
	unsigned int rx_rechecks;
	int cc1, cc2, tcpm_port;
};
static u8 fifo[80], regs[256];
static int used, calls, scheduled, busy, fail, on_packet;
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
#define container_of(w,t,m) ((t *)(w))
#define mutex_lock(p) ((void)0)
#define mutex_unlock(p) ((void)0)
#define enable_irq(p) ((void)0)
#define fusb302_log(...) ((void)0)
#define tcpm_vbus_change(p) assert(0)
#define tcpm_cc_change(p) assert(0)
#define tcpm_pd_hard_reset(p) assert(0)
#define fusb302_handle_togdone(c) (-1)
#define fusb302_pd_reset(c) (-1)
#define fusb302_pd_rx_flush(c) (-1)
#define mod_delayed_work(...) scheduled++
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
}
