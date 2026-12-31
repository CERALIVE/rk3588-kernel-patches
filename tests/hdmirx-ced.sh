#!/bin/sh
# Execute the applied AVP hard IRQ, including the real three-lock predicate.
set -eu
src=${1:?applied tree}/drivers/media/platform/synopsys/hdmirx/snps_hdmirx
tmp=$(mktemp -d)
trap 'rm -f "$tmp/test"; rmdir "$tmp"' EXIT
{
awk '/^#define[[:space:]]/ {print}' "$src.h"
cat <<'C'
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
typedef uint32_t u32;
#define BIT(n) (1U<<(n))
#define HZ 1000
static unsigned long jiffies;
#define time_after_eq(a,b) ((long)((a)-(b))>=0)
#define atomic_set(p,v) (*(p)=(v))
struct v4l2_device { int dummy; };
struct snps_hdmirx_dev {
	struct v4l2_device v4l2_dev;
	u32 regs[0x6000], ced_count, ced_burst;
	unsigned long ced_window;
	struct { int ced_frame; } stream;
};
static struct snps_hdmirx_dev rx;
static int reset;
#define hdmirx_readl(d,r) ((d)->regs[r])
#define hdmirx_writel(d,r,v) ((d)->regs[r]=(v))
#define hdmirx_clear_interrupt(d,r,m) ((d)->regs[(r)-8]&=~(m))
#define process_signal_change(d) (reset++)
#define v4l2_dbg(l,b,d,...) ((void)(d))
C
awk '/^static (void|bool) (signal_not_lock|hdmirx_ced_burst|avpunit_0_int_handler)\(/ {emit=1}
     emit {print}
     /^}/ {emit=0}' "$src.c"
cat <<'C'
static int fire(u32 bits)
{
	bool handled=false;
	rx.regs[AVPUNIT_0_INT_FORCE]=rx.regs[AVPUNIT_0_INT_STATUS]=bits;
	avpunit_0_int_handler(&rx,bits,&handled);
	return handled && !rx.regs[AVPUNIT_0_INT_STATUS] && !rx.regs[AVPUNIT_0_INT_FORCE];
}
#define check(v) do { if (!(v)) { fprintf(stderr,"failed: %s\n",#v); return 1; } } while (0)
int main(void)
{
	int regs[]={ MAINUNIT_STATUS, CMU_STATUS, DMA_STATUS10 };
	u32 masks[]={ TMDSVALID_STABLE_ST, TMDSQPCLK_LOCKED_ST, HDMIRX_LOCK };
	for(int i=0;i<3;i++) rx.regs[regs[i]]=masks[i];
	check(!signal_not_lock(&rx));
	for(int i=0;i<3;i++){
		jiffies+=HZ;
		check(fire(CED_DYN_CNT_CH0_IRQ<<i));
		check(!reset && rx.stream.ced_frame && rx.ced_count==(unsigned)i+1);
		rx.stream.ced_frame=0;
	}
	for(int i=0;i<3;i++){
		rx.regs[regs[i]]=0;
		check(fire(CED_DYN_CNT_CH2_IRQ) && reset==i+1);
		rx.regs[regs[i]]=masks[i];
	}
	jiffies+=HZ;
	for(int i=0;i<7;i++) check(fire(CED_DYN_CNT_CH2_IRQ) && reset==3);
	check(fire(CED_DYN_CNT_CH2_IRQ) && reset==4);
	puts("PASS: isolated CED on each channel, loss of each lock and sustained CED");
}
C
} | cc -std=c11 -Wall -Werror -x c - -o "$tmp/test"
"$tmp/test"
