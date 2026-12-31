"""Execute the real audio helpers with deterministic register/clock failures."""

from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
DRIVER = Path("drivers/media/platform/synopsys/hdmirx/snps_hdmirx.c")
TREE: Path | None = None


def additions(path: str) -> str:
    return "\n".join(line[1:] for line in (ROOT / path).read_text().splitlines()
                     if line.startswith("+") and not line.startswith("+++"))


def function(source: str, name: str, patches: tuple[str, ...] = ()) -> str:
    code = source + "\n"
    for patch in patches:
        for header, body in re.findall(r"^(@@.*?@@[^\n]*)\n(.*?)(?=^@@|^diff --git|\Z)",
                                       patch, re.M | re.S):
            before = "".join(line[1:] + "\n" for line in body.splitlines()
                             if line.startswith((" ", "-")))
            after = "".join(line[1:] + "\n" for line in body.splitlines()
                            if line.startswith((" ", "+")))
            if before not in code:
                assert name not in header, f"Unmatched helper hunk: {header}"
                continue
            assert code.count(before) == 1, f"Unmatched helper hunk: {header}"
            code = code.replace(before, after, 1)
    match = re.search(r"static [^\n]+ " + name + r"\([^;]*?\)\n\{.*?\n\}", code, re.S)
    if match is None:
        raise AssertionError(f"Missing complete helper: {name}")
    return match.group()


PRELUDE = r"""
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <stdio.h>
typedef uint32_t u32;
typedef uint64_t u64;
enum { CMU_TMDSQPCLK_FREQ, PKTDEC_ACR_PH2_1, PKTDEC_ACR_PB3_0,
       PKTDEC_ACR_PB7_4, AUDIO_PROC_CONFIG0, AUDIO_PROC_CONFIG3,
       PKTDEC_AUDIF_PH2_1, PKTDEC_AUDIF_PB3_0, AUDIO_FIFO_STATUS2,
       AUDIO_FIFO_CONTROL, AUDIO_FIFO_THR_PASS, AUDIO_FIFO_THR,
       AUDIO_FIFO_MUTE_THR, GLOBAL_SWENABLE, PKT_2_INT_STATUS, REG_COUNT };
#define PKTDEC_ACR_RCV_IRQ (1U << 3)
#define PKTDEC_AUDIF_RCV_IRQ (1U << 13)
enum { AUDIO_ENABLE = 1U << 9, HDMIRX_AUDIO_INIT_FIFO_STATE = 128 };
#define AFIFO_THR_LOW_QST(x) (((x) & 0x3ffU) << 16)
#define AFIFO_THR_HIGH_QST(x) ((x) & 0x3ffU)
#define AFIFO_THR_MUTE_LOW_QST(x) AFIFO_THR_LOW_QST(x)
#define AFIFO_THR_MUTE_HIGH_QST(x) AFIFO_THR_HIGH_QST(x)
enum { EINVAL = 22, EIO = 5, I2S_EN = 2, SPEAKER_ALLOC_OVR_EN = 65536 };
enum { AFIFO_UNDERFLOW_ST = 1 << 25, AFIFO_OVERFLOW_ST = 1 << 24,
       HDMIRX_AUDIO_INIT_STATE = 512 };
struct work_struct { int unused; };
struct delayed_work { struct work_struct work; };
struct cec { int irq; };
struct device { struct snps_hdmirx_dev *data; };
struct hdmi_codec_daifmt { int fmt; };
struct hdmi_codec_params { u32 sample_rate; };
enum { HDMI_SPDIF = 2, EOPNOTSUPP = 95, ENODEV = 19, EHOSTDOWN = 112, ENOLINK = 67 };
#define dev_dbg(...) ((void)0)
static bool cable = true;
#define tx_5v_power_present(d) (cable)
struct snps_hdmirx_dev {
    void *dev, *audio_clk;
    u32 audio_fs, audio_clkrate, audio_channels;
    bool audio_running, audio_streaming;
    bool audio_link_ready, audio_removing, audio_suspended, audio_setup_pending;
    bool audio_wait_supported;
    bool audio_realign, audio_stable, audio_locked;
    uint8_t audio_trace_left;
    struct work_struct *capture_xrun;
    bool edid_ready;
    uint8_t link_retries;
    int work_lock;
    int hdmi_irq, dma_irq, det_irq, edid_blocks_written;
    struct cec *cec;
    struct delayed_work delayed_work_hotplug, delayed_work_res_change;
    u32 *regs;
    int rst_lock;
    int audio_lock, audio_pre_state;
    struct delayed_work audio_work;
    void (*plugged_cb)(void *, bool);
    void *codec_dev;
};
static u32 regs[REG_COUNT], clock_rate;
static int clock_error, clock_calls, drains, fifo_writes, notifications, queued;
static bool check_order, clear_acr;
static int enables;
static unsigned long queued_delay;
static int irqs, hotplug, power_error, sleep_error, disables;
static bool expect_pending_at_drain;
static struct snps_hdmirx_dev *draining;
static struct work_struct xrun;
static bool pending, unlocked, queue_at_drain;
static int requests;
#define signal_not_lock(d) (unlocked)
#define dev_info_ratelimited(dev, format, ...) do { if (0) printf(format, __VA_ARGS__); } while (0)
static inline bool schedule_work(struct work_struct *w)
{
    assert(w == &xrun && !pending && draining->audio_running);
    pending = true;
    requests++;
    return true;
}
static inline void cancel_work_sync(struct work_struct *w)
{
    assert(w == &xrun && !draining->audio_running);
    pending = false;
}
#define __maybe_unused
#define dev_get_drvdata(dev) ((dev)->data)
#define guard(type) guard_##type
#define guard_mutex lockdep_assert_held
#define guard_raw_spinlock_irqsave int *held __attribute__((cleanup(unlock_packet))) = lock_packet
#define scoped_guard(type,p) for (int *held=lock_packet(p); held; unlock_packet(&held),held=NULL)
static inline int *lock_packet(int *lock)
{
    assert(!*lock);
    *lock = 1;
    return lock;
}
static inline void unlock_packet(int **lock)
{
    assert(**lock == 1);
    **lock = 0;
}
static inline u32 readl(u32 *p)
{
    assert(draining->rst_lock == 1);
    if (p == &regs[PKTDEC_ACR_PB7_4] && clear_acr)
        regs[PKT_2_INT_STATUS] &= ~PKTDEC_ACR_RCV_IRQ;
    return *p;
}
static inline void enable_delayed_work(struct delayed_work *work)
{
    assert(work == &draining->delayed_work_res_change ||
           work == &draining->delayed_work_hotplug);
    assert(irqs == (draining->cec->irq | draining->hdmi_irq | draining->dma_irq));
}
#define mutex_lock(lock) assert(!(*(lock))++)
#define mutex_unlock(lock) assert((*(lock))-- == 1)
#define hdmirx_enable(dev) power_error
#define hdmirx_disable(dev) (sleep_error)
#define hdmirx_disable_irq(dev) (disables++, irqs &= ~7)
#define disable_irq(irq) (irqs &= ~(irq))
#define enable_irq(irq) (irqs |= (irq))
#define hdmirx_write_edid_data(...) abort()
#define hdmirx_hpd_ctrl(...) abort()
#define system_dfl_wq (&hotplug)
#define mod_delayed_work queue_delayed_work
#define container_of(p, t, m) ((t *)((char *)(p) - offsetof(t, m)))
#define to_delayed_work(p) container_of(p, struct delayed_work, work)
#define system_unbound_wq NULL
#define msecs_to_jiffies(x) (x)
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x, v) ((x) = (v))
#define lockdep_assert_held(x) assert(*(x) == 1)
#define dev_err_ratelimited(...) ((void)0)
#define dev_warn_ratelimited(...) ((void)0)
#define snd_ctl_notify(...) (notifications++)
#define snd_pcm_stop_xrun(...) (notifications++)
#define v4l2_event_queue(...) (notifications++)
#define swab32(x) __builtin_bswap32(x)
static u64 div_u64(u64 n, u32 d) { return n / d; }
#define div64_u64(n, d) ((n) / (d))
static u32 hdmirx_readl(struct snps_hdmirx_dev *d, int reg)
{ (void)d; return regs[reg]; }
static void hdmirx_writel(struct snps_hdmirx_dev *d, int reg, u32 value)
{
    (void)d;
    /* RK3588 TRM Part 2, table 25-13: gate I2S inside the audio enable. */
    if (check_order && reg == GLOBAL_SWENABLE) {
        assert(!(regs[AUDIO_PROC_CONFIG0] & I2S_EN));
        assert((value & ~AUDIO_ENABLE) == 1);
        if (value & AUDIO_ENABLE)
            enables++;
    }
    if (check_order && reg == AUDIO_PROC_CONFIG0) {
        assert(value & 0x10);
        if (value & I2S_EN)
            assert(regs[GLOBAL_SWENABLE] & AUDIO_ENABLE);
    }
    if (reg == AUDIO_FIFO_CONTROL) {
        assert(value == (fifo_writes % 2 == 0 ? 1U : 0U));
        fifo_writes++;
    }
    regs[reg] = value;
}
static void hdmirx_update_bits(struct snps_hdmirx_dev *d, int reg, u32 mask, u32 v)
{ hdmirx_writel(d, reg, (regs[reg] & ~mask) | v); }
static int clk_set_rate(void *clk, u32 rate)
{ (void)clk; clock_rate = rate; clock_calls++; return clock_error; }
static void cancel_delayed_work_sync(struct delayed_work *work)
{
    assert(work == &draining->audio_work);
    assert(!draining->audio_running);
    assert(draining->audio_setup_pending == expect_pending_at_drain);
    if (queue_at_drain) {
        /* A worker that already saw audio_running can still queue on exit. */
        assert(draining->capture_xrun == &xrun && !pending);
        pending = true;
        requests++;
        queue_at_drain = false;
    }
    drains++;
}
static void usleep_range(int low, int high)
{ assert(low == 200 && high == 210 && regs[AUDIO_FIFO_CONTROL] == 1); }
static void queue_delayed_work(void *q, struct delayed_work *work, unsigned long delay)
{
    if (q == system_dfl_wq) {
        assert(work == &draining->delayed_work_hotplug && delay == 110);
        hotplug++;
        return;
    }
    assert(q == system_unbound_wq && work == &draining->audio_work);
    queued++;
    queued_delay = delay;
}
static void notify(void *dev, bool present)
{ (void)dev; (void)present; notifications++; }
static void source_audio(u32 fs, u32 channels, u32 coding_type)
{
    regs[PKT_2_INT_STATUS] = PKTDEC_ACR_RCV_IRQ | PKTDEC_AUDIF_RCV_IRQ;
    /* 148.5 MHz TMDS; CTS/N pairs recover exact source rates. */
    regs[CMU_TMDSQPCLK_FREQ] = 37125;
    regs[PKTDEC_ACR_PB3_0] = swab32(fs == 44100 ? 165000 : 148500);
    regs[PKTDEC_ACR_PB7_4] = swab32((fs == 44100 ? 6272 : fs * 128 / 1000) << 8);
    /* PB0 checksum, PB1 coding type [7:4] and channel count [2:0]. */
    u32 pb1 = (coding_type << 4) | (channels - 1);
    regs[PKTDEC_AUDIF_PB3_0] = (pb1 << 8) | ((0U - 0x84 - 1 - 10 - pb1) & 0xff);
}
"""

HOTPLUG = r"""
/* Model only link teardown and the plugin's packet receipt clear. */
#define v4l2_ctrl_s_ctrl(...) ((void)0)
#define v4l2_dbg(...) ((void)0)
static void hdmirx_plugout(struct snps_hdmirx_dev *d)
{
    assert(d->work_lock);
    hdmirx_audio_link(d, false);
}
static void hdmirx_plugin(struct snps_hdmirx_dev *d)
{
    assert(d->work_lock && !d->audio_link_ready);
    regs[PKT_2_INT_STATUS] &= ~(PKTDEC_ACR_RCV_IRQ | PKTDEC_AUDIF_RCV_IRQ);
    hdmirx_audio_link(d, true);
}
"""

MAIN = r"""
int main(int argc, char **argv)
{
    static struct snps_hdmirx_dev d = { .audio_fs = 44100, .audio_clkrate = 5644800,
                               .audio_running = true, .audio_streaming = true,
                               .audio_channels = 2, .audio_lock = 1,
                               .plugged_cb = notify };
    static struct cec cec = { .irq = 8 };
    struct device dev = { .data = &d };
    d.hdmi_irq = 1;
    d.dma_irq = 2;
    d.det_irq = 4;
    d.cec = &cec;
    draining = &d;
    d.regs = regs;
    assert(argc == 2);
    int scenario = atoi(argv[1]);
    struct hdmi_codec_daifmt i2s = {0};
    struct hdmi_codec_params request = {48000};
    switch (scenario) {
    case 38:
        /* ACP configures and closes. A real reader may stay open instead. */
        d.audio_streaming = d.audio_running = false;
        d.capture_xrun = &xrun;
        cable = false;
        source_audio(96000, 8, 1); /* stale packet from the previous link */
        assert(!hdmirx_audio_hw_params(&dev, NULL, &i2s, &request));
        assert(d.audio_streaming && !d.audio_running && !d.audio_setup_pending);
        assert(d.audio_fs == 48000 && !clock_calls && !fifo_writes && !queued);
        shutdown_audio(&dev);
        assert(!d.audio_streaming && !d.capture_xrun);
        cable = true;
        hdmirx_audio_link(&d, true);
        assert(!clock_calls && !queued && !requests);
        hdmirx_audio_link(&d, false);
        d.capture_xrun = &xrun;
        request.sample_rate = 44100;
        assert(!hdmirx_audio_hw_params(&dev, NULL, &i2s, &request));
        request.sample_rate = 48000;
        assert(!hdmirx_audio_hw_params(&dev, NULL, &i2s, &request));
        assert(d.audio_fs == 48000 && !clock_calls && !queued);
        regs[PKT_2_INT_STATUS] = 0;
        hdmirx_audio_link(&d, true);
        assert(d.audio_running && clock_rate == 48000 * 128 && queued == 1);
        hdmirx_audio_work(&d.audio_work.work);
        assert(!requests);
        source_audio(48000, 2, 1);
        regs[AUDIO_FIFO_STATUS2] = HDMIRX_AUDIO_INIT_STATE;
        hdmirx_audio_work(&d.audio_work.work);
        assert(!requests);
        hdmirx_audio_work(&d.audio_work.work);
        assert(requests == 1 && pending);
        shutdown_audio(&dev);
        assert(!pending && !d.audio_running && !d.capture_xrun);
        break;
    case 39:
        d.audio_streaming = d.audio_running = false;
        d.audio_removing = true;
        assert(hdmirx_audio_hw_params(&dev, NULL, &i2s, &request) == -ENODEV);
        d.audio_removing = false;
        d.audio_suspended = true;
        assert(hdmirx_audio_hw_params(&dev, NULL, &i2s, &request) == -EHOSTDOWN);
        assert(!d.audio_streaming && !d.audio_running && !queued && !drains);
        assert(!clock_calls && !fifo_writes && !requests);
        break;
    case 40:
        /* Initial 5 V does not imply clock lock. No second plug IRQ. */
        d.audio_streaming = d.audio_running = false;
        d.capture_xrun = &xrun;
        d.audio_link_ready = true;
        unlocked = true;
        assert(!hdmirx_audio_hw_params(&dev, NULL, &i2s, &request));
        hdmirx_audio_work(&d.audio_work.work);
        assert(!requests);
        source_audio(48000, 2, 1);
        regs[AUDIO_FIFO_STATUS2] = HDMIRX_AUDIO_INIT_STATE;
        unlocked = false;
        hdmirx_audio_work(&d.audio_work.work);
        assert(!requests);
        hdmirx_audio_work(&d.audio_work.work);
        assert(requests == 1 && pending);
        break;
    case 37:
        d.capture_xrun = &xrun;
        d.audio_link_ready = true;
        source_audio(48000, 2, 1);
        regs[AUDIO_FIFO_STATUS2] = HDMIRX_AUDIO_INIT_STATE;
        assert(!hdmirx_audio_hw_params(&dev, NULL, &i2s, &request));
        hdmirx_audio_work(&d.audio_work.work);
        hdmirx_audio_work(&d.audio_work.work);
        assert(!requests);
        for (int i = 0; i < 2; i++) {
            /* 5 V stays high. No hotplug callback, no new hw_params. */
            unlocked = true;
            regs[PKT_2_INT_STATUS] = 0;
            regs[AUDIO_FIFO_STATUS2] = AFIFO_UNDERFLOW_ST;
            hdmirx_audio_work(&d.audio_work.work);
            regs[AUDIO_FIFO_STATUS2] = 0;
            hdmirx_audio_work(&d.audio_work.work);
            assert(!pending && requests == i && cable && d.audio_link_ready);
            unlocked = false;
            source_audio(48000, 2, 1);
            regs[AUDIO_FIFO_STATUS2] = HDMIRX_AUDIO_INIT_STATE;
            hdmirx_audio_work(&d.audio_work.work);
            assert(!pending);
            hdmirx_audio_work(&d.audio_work.work);
            assert(pending && requests == i + 1);
            pending = false;
            hdmirx_audio_work(&d.audio_work.work);
            assert(!pending && requests == i + 1);
        }
        break;
    case 36:
        d.capture_xrun = &xrun;
        queue_at_drain = true;
        shutdown_audio(&dev);
        assert(requests == 1 && !queue_at_drain);
        assert(!pending && !d.capture_xrun);
        break;
    case 35:
        d.capture_xrun = &xrun;
        d.audio_link_ready = true;
        source_audio(48000, 2, 1);
        regs[AUDIO_FIFO_STATUS2] = HDMIRX_AUDIO_INIT_STATE;
        assert(!hdmirx_audio_hw_params(&dev, NULL, &i2s, &request));
        hdmirx_audio_work(&d.audio_work.work);
        hdmirx_audio_work(&d.audio_work.work);
        assert(!requests && !pending);
        /* The cable and PCM stay open throughout both format changes. */
        source_audio(768000, 8, 9);
        hdmirx_audio_work(&d.audio_work.work);
        assert(d.audio_setup_pending && !(regs[AUDIO_PROC_CONFIG0] & I2S_EN));
        source_audio(48000, 2, 1);
        clock_error = -EIO;
        hdmirx_audio_work(&d.audio_work.work);
        assert(d.audio_setup_pending && !requests);
        clock_error = 0;
        hdmirx_audio_work(&d.audio_work.work);
        assert(!d.audio_setup_pending && (regs[AUDIO_PROC_CONFIG0] & I2S_EN));
        hdmirx_audio_work(&d.audio_work.work);
        assert(!requests && !pending);
        hdmirx_audio_work(&d.audio_work.work);
        assert(requests == 1 && pending);
        pending = false;
        hdmirx_audio_work(&d.audio_work.work);
        assert(requests == 1 && !pending);
        break;
    case 34:
        d.capture_xrun = &xrun;
        d.audio_link_ready = true;
        source_audio(48000, 2, 1);
        for (int i = 0; i < 3; i++) {
            hdmirx_audio_link(&d, false);
            assert(!pending);
            clock_error = -EIO;
            hdmirx_audio_link(&d, true);
            hdmirx_audio_work(&d.audio_work.work);
            assert(d.audio_setup_pending && !pending);
            clock_error = 0;
            hdmirx_audio_work(&d.audio_work.work);
            assert(!d.audio_setup_pending && !pending);
            regs[AUDIO_FIFO_STATUS2] = HDMIRX_AUDIO_INIT_STATE;
            hdmirx_audio_work(&d.audio_work.work);
            regs[AUDIO_FIFO_STATUS2] = 0;
            hdmirx_audio_work(&d.audio_work.work);
            regs[AUDIO_FIFO_STATUS2] = HDMIRX_AUDIO_INIT_STATE;
            hdmirx_audio_work(&d.audio_work.work);
            assert(!pending);
            hdmirx_audio_work(&d.audio_work.work);
            assert(pending && requests == i + 1);
            if (i == 1) {
                assert(!hdmirx_audio_hw_params(&dev, NULL, &i2s, &request));
                assert(!pending);
            }
        }
        d.audio_lock = 0;
        remove_audio(&d);
        assert(!pending);
        break;
    case 33:
        d.capture_xrun = &xrun;
        d.audio_link_ready = true;
        source_audio(48000, 2, 1);
        regs[AUDIO_FIFO_STATUS2] = HDMIRX_AUDIO_INIT_STATE;
        assert(!hdmirx_audio_hw_params(&dev, NULL, &i2s, &request));
        for (int i = 0; i < 3; i++)
            hdmirx_audio_work(&d.audio_work.work);
        assert(!requests);
        hdmirx_audio_link(&d, false);
        assert(!requests && !d.audio_running);
        regs[PKT_2_INT_STATUS] = 0;
        hdmirx_audio_link(&d, true);
        for (int i = 0; i < 2; i++)
            hdmirx_audio_work(&d.audio_work.work);
        source_audio(48000, 2, 1);
        unlocked = true;
        hdmirx_audio_work(&d.audio_work.work);
        unlocked = false;
        hdmirx_audio_work(&d.audio_work.work);
        regs[AUDIO_FIFO_STATUS2] = AFIFO_OVERFLOW_ST;
        hdmirx_audio_work(&d.audio_work.work);
        regs[AUDIO_FIFO_STATUS2] = HDMIRX_AUDIO_INIT_STATE;
        hdmirx_audio_work(&d.audio_work.work);
        assert(!requests);
        hdmirx_audio_work(&d.audio_work.work);
        assert(requests == 1 && pending);
        pending = false; /* codec ran the request */
        hdmirx_audio_work(&d.audio_work.work);
        assert(requests == 1);
        hdmirx_audio_link(&d, false);
        hdmirx_audio_link(&d, true);
        hdmirx_audio_work(&d.audio_work.work);
        hdmirx_audio_work(&d.audio_work.work);
        assert(requests == 2 && pending);
        shutdown_audio(&dev);
        assert(!pending && !d.capture_xrun);
        break;
    case 32:
        source_audio(768000, 8, 9);
        hdmirx_audio_link(&d, true);
        expect_pending_at_drain = true;
        d.audio_lock = 0;
        assert(!hdmirx_suspend(&dev));
        expect_pending_at_drain = false;
        d.audio_lock = 1;
        /* hdmirx_disable calls plugout while audio_suspended is set. */
        hdmirx_audio_link(&d, false);
        d.audio_lock = 0;
        regs[PKT_2_INT_STATUS] = 0;
        assert(!hdmirx_resume(&dev));
        assert(!clock_calls && !fifo_writes && !regs[GLOBAL_SWENABLE] && hotplug == 1);
        d.audio_lock = 1;
        hdmirx_delayed_work_hotplug(&d.delayed_work_hotplug.work);
        assert(!clock_calls && d.audio_running && queued_delay == 1000);
        source_audio(96000, 2, 1);
        clock_error = -EIO;
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 1 && !fifo_writes && !regs[GLOBAL_SWENABLE]);
        regs[PKT_2_INT_STATUS] = 0;
        clock_error = 0;
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 1 && !fifo_writes && !regs[GLOBAL_SWENABLE]);
        source_audio(48000, 2, 1);
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 2 && clock_rate == 6144000 && fifo_writes == 2);
        assert(regs[GLOBAL_SWENABLE] == AUDIO_ENABLE && queued_delay == 200);
        break;
    case 27:
        d.audio_streaming = d.audio_running = false;
        d.audio_fs = d.audio_clkrate = 0;
        d.audio_link_ready = true;
        source_audio(768000, 8, 9);
        assert(!hdmirx_audio_hw_params(&dev, NULL, &i2s, &request));
        assert(!clock_calls && !fifo_writes && !regs[GLOBAL_SWENABLE]);
        assert(d.audio_running && d.audio_streaming && queued_delay == 1000);
        source_audio(96000, 8, 1);
        regs[PKT_2_INT_STATUS] = 0;
        hdmirx_audio_work(&d.audio_work.work);
        assert(!clock_calls && !fifo_writes && !regs[GLOBAL_SWENABLE]);
        clear_acr = true;
        regs[PKT_2_INT_STATUS] = PKTDEC_ACR_RCV_IRQ;
        hdmirx_audio_work(&d.audio_work.work);
        assert(!clock_calls && !fifo_writes && !regs[GLOBAL_SWENABLE]);
        clear_acr = false;
        regs[PKT_2_INT_STATUS] = PKTDEC_ACR_RCV_IRQ;
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 1 && clock_rate == 12288000 && fifo_writes == 2);
        assert(d.audio_channels == 2 && regs[AUDIO_PROC_CONFIG0] == I2S_EN);
        assert(regs[GLOBAL_SWENABLE] == AUDIO_ENABLE && queued_delay == 200);
        break;
    case 28:
    case 29:
        d.audio_link_ready = true;
        d.audio_streaming = d.audio_running = false;
        regs[GLOBAL_SWENABLE] = 1;
        source_audio(768000, 8, 9);
        regs[PKT_2_INT_STATUS] = 0;
        if (scenario == 29) {
            assert(!hdmirx_audio_hw_params(&dev, NULL, &i2s, &request));
            assert(clock_rate == 6144000 && regs[GLOBAL_SWENABLE] == (1 | AUDIO_ENABLE));
            source_audio(96000, 8, 1);
        }
        clock_error = -EIO;
        assert(hdmirx_audio_hw_params(&dev, NULL, &i2s, &request) == -EIO);
        assert(!d.audio_running && !d.audio_streaming && !d.audio_setup_pending);
        assert(regs[GLOBAL_SWENABLE] == 1 && !(regs[AUDIO_PROC_CONFIG0] & I2S_EN));
        assert(d.audio_clkrate == (scenario == 29 ? 6144000U : 5644800U));
        hdmirx_audio_work(&d.audio_work.work);
        assert(queued == (scenario == 29) && fifo_writes == 2 * queued);
        clock_error = 0;
        assert(!hdmirx_audio_hw_params(&dev, NULL, &i2s, &request));
        assert(d.audio_fs == (scenario == 29 ? 96000U : 48000U));
        assert(regs[GLOBAL_SWENABLE] == (1 | AUDIO_ENABLE) && d.audio_running);
        break;
    case 30: {
        const u32 faults[] = { AFIFO_UNDERFLOW_ST, AFIFO_OVERFLOW_ST,
                               AFIFO_UNDERFLOW_ST | AFIFO_OVERFLOW_ST };
        source_audio(44100, 2, 1);
        for (int i = 0; i < 3; i++) {
            int calls = clock_calls, writes = fifo_writes;
            d.audio_pre_state = 600;
            d.audio_clkrate = 5645000;
            clock_error = -EIO;
            regs[AUDIO_FIFO_STATUS2] = faults[i] | 700;
            hdmirx_audio_work(&d.audio_work.work);
            assert(clock_calls == calls + 1 && d.audio_clkrate == 5645000);
            assert(!d.audio_pre_state && fifo_writes == writes + 2);
            clock_error = 0;
            regs[AUDIO_FIFO_STATUS2] = 720;
            hdmirx_audio_work(&d.audio_work.work);
            assert(clock_calls == calls + 1 && d.audio_pre_state == 720);
            regs[AUDIO_FIFO_STATUS2] = 730;
            hdmirx_audio_work(&d.audio_work.work);
            assert(clock_calls == calls + 2 && clock_rate == 5647540);
        }
        break;
    }
    case 31:
        check_order = true;
        regs[GLOBAL_SWENABLE] = 1;
        regs[AUDIO_PROC_CONFIG0] = 0x10;
        d.audio_link_ready = true;
        d.audio_streaming = d.audio_running = false;
        for (int open = 0; open < 2; open++) {
            source_audio(48000, open ? 2 : 8, 1);
            assert(!hdmirx_audio_hw_params(&dev, NULL, &i2s, &request));
            assert(enables == open + 1 && (regs[AUDIO_PROC_CONFIG0] & I2S_EN));
            assert(d.audio_channels == (open ? 2U : 8U));
            shutdown_audio(&dev);
            assert(regs[GLOBAL_SWENABLE] == 1 && !(regs[AUDIO_PROC_CONFIG0] & I2S_EN));
        }
        break;
    case 0:
        clock_error = -EIO;
        assert(hdmirx_audio_set_fs(&d, 48000) == -EIO);
        assert(d.audio_fs == 44100 && d.audio_clkrate == 5644800);
        assert(clock_calls == 1);
        break;
    case 1:
        assert(hdmirx_audio_set_fs(&d, 48000) == 0);
        assert(d.audio_fs == 48000 && d.audio_clkrate == 6144000);
        break;
    case 2:
        assert(hdmirx_audio_closest_fs(768000) == 0);
        assert(hdmirx_audio_set_fs(&d, 768000) == -EINVAL);
        assert(hdmirx_audio_set_fs(&d, 0) == -EINVAL);
        assert(hdmirx_audio_set_fs(&d, 48001) == -EINVAL);
        assert(clock_calls == 0);
        break;
    case 3:
        /* 148.5 MHz, CTS=148500 (0x24414), N=6144 (0x1800). */
        regs[CMU_TMDSQPCLK_FREQ] = 37125;
        regs[PKTDEC_ACR_PB3_0] = 0x14440200;
        regs[PKTDEC_ACR_PB7_4] = 0x00001800;
        assert(hdmirx_audio_fs(&d, NULL) == 48000);
        /* CTS=165000, N=6272 recovers 44.1 kHz, not a fallback. */
        regs[PKTDEC_ACR_PB3_0] = 0x88840200;
        regs[PKTDEC_ACR_PB7_4] = 0x00801800;
        assert(hdmirx_audio_fs(&d, NULL) == 44100);
        regs[PKTDEC_ACR_PB3_0] = 0;
        assert(hdmirx_audio_fs(&d, NULL) == 0);
        break;
    case 4:
        hdmirx_audio_stop(&d);
        assert(!d.audio_running && drains == 1);
        break;
    case 5:
        hdmirx_audio_route(&d, 8);
        assert(d.audio_channels == 8);
        assert(regs[AUDIO_PROC_CONFIG0] == (SPEAKER_ALLOC_OVR_EN | I2S_EN));
        assert(regs[AUDIO_PROC_CONFIG3] == 0xffffffff);
        hdmirx_audio_route(&d, 2);
        assert(d.audio_channels == 2 && regs[AUDIO_PROC_CONFIG0] == I2S_EN);
        break;
    case 6: {
        const u32 rates[] = { 44100, 48000, 96000 };
        for (unsigned int from = 0; from < 3; from++)
            for (unsigned int to = 0; to < 3; to++) {
                if (from == to)
                    continue;
                d.audio_fs = rates[from];
                d.audio_clkrate = rates[from] * 128;
                d.audio_pre_state = 600;
                source_audio(rates[to], 2, 1);
                regs[AUDIO_FIFO_STATUS2] = 600;
                int writes = fifo_writes, calls = clock_calls, runs = queued;
                hdmirx_audio_work(&d.audio_work.work);
                assert(d.audio_fs == rates[to] && clock_rate == rates[to] * 128);
                assert(d.audio_clkrate == clock_rate && clock_calls == calls + 1);
                assert(fifo_writes == writes + 2 && d.audio_pre_state == 0);
                assert(d.audio_running && d.audio_streaming && notifications == 0);
                assert(queued == runs + 1 && queued_delay == 200);
            }
        break;
    }
    case 7:
        for (int i = 0; i < 2; i++) {
            u32 channels = i == 0 ? 8 : 2;
            source_audio(44100, channels, 1);
            d.audio_pre_state = 600;
            int writes = fifo_writes, runs = queued;
            hdmirx_audio_work(&d.audio_work.work);
            assert(d.audio_channels == channels && d.audio_fs == 44100);
            assert(regs[AUDIO_PROC_CONFIG0] ==
                   (I2S_EN | (channels > 2 ? SPEAKER_ALLOC_OVR_EN : 0)));
            if (channels > 2)
                assert(regs[AUDIO_PROC_CONFIG3] == 0xffffffff);
            assert(fifo_writes == writes + 2 && d.audio_pre_state == 0);
            assert(d.audio_running && d.audio_streaming && notifications == 0);
            assert(queued == runs + 1 && queued_delay == 200);
        }
        break;
    case 8:
        /* AC-3's coding type is ignored: a supported recovered rate is adopted. */
        source_audio(48000, 2, 2);
        hdmirx_audio_work(&d.audio_work.work);
        assert(d.audio_fs == 48000 && d.audio_clkrate == 6144000);
        assert(fifo_writes == 2 && d.audio_pre_state == 0 && queued_delay == 200);
        /* HBR's 768 kHz transport rate is invalid, leaving the stream armed. */
        source_audio(768000, 8, 9);
        regs[PKT_2_INT_STATUS] = 0; /* Unconfirmed packet body. */
        d.audio_pre_state = 600;
        regs[AUDIO_FIFO_STATUS2] = 700;
        hdmirx_audio_work(&d.audio_work.work);
        assert(d.audio_fs == 48000 && d.audio_channels == 2 && clock_calls == 1);
        assert(fifo_writes == 2 && d.audio_pre_state == 600 && queued_delay == 1000);
        assert(queued == 2 && d.audio_running && d.audio_streaming && notifications == 0);
        break;
    case 9: {
        const u32 faults[] = { AFIFO_UNDERFLOW_ST, AFIFO_OVERFLOW_ST,
                              AFIFO_UNDERFLOW_ST | AFIFO_OVERFLOW_ST };
        for (unsigned int i = 0; i < 3; i++)
            for (unsigned int valid = 0; valid < 2; valid++) {
                source_audio(valid ? 96000 : 768000, 8, valid ? 1 : 9);
                if (!valid)
                    regs[PKT_2_INT_STATUS] = 0;
                d.audio_fs = 44100;
                d.audio_clkrate = 5644800;
                d.audio_channels = 2;
                d.audio_pre_state = 600;
                regs[AUDIO_FIFO_STATUS2] = faults[i] | 700;
                int writes = fifo_writes, calls = clock_calls, runs = queued;
                hdmirx_audio_work(&d.audio_work.work);
                assert(fifo_writes == writes + 2 && d.audio_pre_state == 0);
                assert(d.audio_fs == (valid ? 96000U : 44100U));
                assert(d.audio_channels == (valid ? 8U : 2U));
                assert(d.audio_clkrate == (valid ? 12288000U : 5644800U));
                assert(clock_calls == calls + (int)valid);
                assert(d.audio_running && d.audio_streaming && notifications == 0);
                assert(queued == runs + 1 && queued_delay == 200);
            }
        break;
    }
    case 10:
        regs[GLOBAL_SWENABLE] = AUDIO_ENABLE;
        regs[AUDIO_FIFO_THR] = 0x00300150;
        regs[AUDIO_FIFO_MUTE_THR] = 0x00100170;
        clock_error = -EIO;
        hdmirx_audio_link(&d, true);
        assert(!(regs[GLOBAL_SWENABLE] & AUDIO_ENABLE));
        assert(regs[AUDIO_FIFO_THR] == 0x00300150);
        assert(regs[AUDIO_FIFO_MUTE_THR] == 0x00100170);
        assert(queued == 1 && queued_delay == 1000 && clock_calls == 1);
        source_audio(48000, 8, 1);
        regs[AUDIO_FIFO_STATUS2] = AFIFO_OVERFLOW_ST;
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 2 && queued == 2 && queued_delay == 1000);
        assert(d.audio_fs == 44100 && d.audio_clkrate == 5644800);
        assert(!regs[GLOBAL_SWENABLE] && !fifo_writes && d.audio_channels == 2);
        assert(regs[AUDIO_FIFO_THR] == 0x00300150);
        assert(regs[AUDIO_FIFO_MUTE_THR] == 0x00100170);
        clock_error = 0;
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 3 && d.audio_fs == 48000 && d.audio_channels == 8);
        assert(regs[GLOBAL_SWENABLE] == AUDIO_ENABLE && fifo_writes == 2);
        assert(regs[AUDIO_FIFO_THR_PASS] == 128 && queued == 3 && queued_delay == 200);
        assert(regs[AUDIO_FIFO_THR] == 0x00200160);
        assert(regs[AUDIO_FIFO_MUTE_THR] == 0x00080178);
        regs[AUDIO_FIFO_STATUS2] = 0;
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 3 && fifo_writes == 2 && queued == 4);
        break;
    case 11:
        for (int cancel = 0; cancel < 4; cancel++) {
            d.audio_suspended = d.audio_removing = false;
            d.audio_streaming = true;
            clock_error = -EIO;
            hdmirx_audio_link(&d, true);
            assert(d.audio_running && queued_delay == 1000);
            int runs = queued, calls = clock_calls, stops = drains;
            expect_pending_at_drain = true;
            if (cancel == 0) {
                hdmirx_audio_link(&d, false);
            } else if (cancel == 1) {
                d.audio_lock = 0;
                assert(hdmirx_suspend(&dev) == 0);
                assert(d.audio_suspended && !d.audio_lock);
                d.audio_lock = 1;
            } else if (cancel == 2) {
                d.audio_lock = 0;
                remove_audio(&d);
                assert(d.audio_removing && !d.audio_lock);
                d.audio_lock = 1;
            } else {
                regs[GLOBAL_SWENABLE] = AUDIO_ENABLE;
                shutdown_audio(&dev);
                assert(!d.audio_streaming && !regs[GLOBAL_SWENABLE]);
            }
            assert(drains == stops + 1 && !d.audio_running && !d.audio_setup_pending);
            expect_pending_at_drain = false;
            clock_error = 0;
            hdmirx_audio_work(&d.audio_work.work);
            if (cancel != 0)
                hdmirx_audio_link(&d, true);
            assert(queued == runs && clock_calls == calls && !regs[GLOBAL_SWENABLE]);
        }
        break;
    case 16: {
        const u32 rates[] = { 44100, 48000, 96000 };
        for (int from = 0; from < 3; from++)
            for (int to = 0; to < 3; to++) {
                hdmirx_audio_link(&d, false);
                d.audio_fs = rates[from];
                source_audio(rates[to], 2, 1);
                regs[PKT_2_INT_STATUS] = PKTDEC_ACR_RCV_IRQ;
                int calls = clock_calls;
                hdmirx_audio_link(&d, true);
                assert(clock_calls == calls + 1 && clock_rate == rates[to] * 128);
                assert(d.audio_fs == rates[to] && queued_delay == 200);
                hdmirx_audio_work(&d.audio_work.work);
                assert(clock_calls == calls + 1);
            }
        break;
    }
    case 17:
        /* A cached body alone is not evidence from the new connection. */
        source_audio(96000, 8, 1);
        regs[PKT_2_INT_STATUS] = 0;
        hdmirx_audio_link(&d, true);
        assert(clock_rate == 44100 * 128);
        assert(d.audio_channels == 2 && regs[AUDIO_PROC_CONFIG0] == I2S_EN);
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 1 && d.audio_fs == 44100);
        regs[AUDIO_FIFO_STATUS2] = AFIFO_UNDERFLOW_ST;
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 1 && fifo_writes == 4);
        clock_error = -EIO;
        hdmirx_audio_link(&d, true);
        clock_error = 0;
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 3 && clock_rate == 44100 * 128);
        assert(d.audio_channels == 2 && regs[AUDIO_PROC_CONFIG0] == I2S_EN);
        regs[AUDIO_FIFO_STATUS2] = 0;
        source_audio(44100, 8, 1);
        hdmirx_audio_work(&d.audio_work.work);
        assert(d.audio_channels == 8 && (regs[AUDIO_PROC_CONFIG0] & SPEAKER_ALLOC_OVR_EN));
        regs[PKT_2_INT_STATUS] = PKTDEC_ACR_RCV_IRQ;
        source_audio(0, 2, 1);
        hdmirx_audio_link(&d, true);
        assert(clock_rate == 44100 * 128 && !d.audio_setup_pending);
        break;
    case 18:
        source_audio(48000, 2, 1);
        assert(!hdmirx_audio_setup(&d, 48000));
        regs[AUDIO_FIFO_STATUS2] = 720;
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 1 && d.audio_pre_state == 720);
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 1);
        regs[AUDIO_FIFO_STATUS2] = 730;
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 2 && clock_rate == 6146765);
        regs[AUDIO_FIFO_STATUS2] = AFIFO_OVERFLOW_ST;
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 3 && clock_rate == 6144000 && !d.audio_pre_state);
        regs[AUDIO_FIFO_STATUS2] = 720;
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 3 && d.audio_pre_state == 720);
        regs[AUDIO_FIFO_STATUS2] = 300;
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 4 && clock_rate == 6141235);
        regs[AUDIO_FIFO_STATUS2] = 0;
        hdmirx_audio_work(&d.audio_work.work);
        regs[AUDIO_FIFO_STATUS2] = 720;
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 4 && d.audio_pre_state == 720);
        break;
    case 22:
        d.audio_pre_state = 300;
        source_audio(0, 2, 1);
        hdmirx_audio_work(&d.audio_work.work);
        source_audio(44100, 2, 1);
        regs[AUDIO_FIFO_STATUS2] = 720;
        hdmirx_audio_work(&d.audio_work.work);
        assert(!clock_calls && d.audio_pre_state == 720);
        break;
    case 23: {
        struct hdmi_codec_daifmt fmt = {0};
        struct hdmi_codec_params params = {48000};
        source_audio(768000, 8, 9);
        hdmirx_audio_link(&d, true);
        expect_pending_at_drain = true;
        for (int gap = 0; gap < 2; gap++) {
            if (gap)
                regs[PKT_2_INT_STATUS] = 0;
            assert(!hdmirx_audio_hw_params(&dev, NULL, &fmt, &params));
            assert(!clock_calls && !fifo_writes && !regs[GLOBAL_SWENABLE]);
            assert(d.audio_wait_supported && d.audio_setup_pending && queued_delay == 1000);
        }
        source_audio(96000, 2, 1);
        hdmirx_audio_work(&d.audio_work.work);
        assert(clock_calls == 1 && d.audio_fs == 96000 && regs[GLOBAL_SWENABLE] == AUDIO_ENABLE);
        break;
    }
    case 24:
    case 25:
        cable = scenario == 25;
        if (cable)
            source_audio(768000, 8, 9);
        d.audio_suspended = true;
        d.audio_running = false;
        d.audio_lock = 0;
        assert(!hdmirx_resume(&dev));
        hdmirx_audio_work(&d.audio_work.work);
        assert(!clock_calls && !queued && !fifo_writes && !regs[GLOBAL_SWENABLE]);
        assert(hotplug == 1 && irqs == 15 && d.audio_streaming && !d.audio_running);
        if (cable) {
            d.audio_lock = 1;
            hdmirx_delayed_work_hotplug(&d.delayed_work_hotplug.work);
            assert(!regs[PKT_2_INT_STATUS] && !d.work_lock && drains == 2);
            assert(d.audio_running && queued_delay == 1000);
            source_audio(0, 8, 1);
            hdmirx_audio_work(&d.audio_work.work);
            assert(!clock_calls && !fifo_writes && !regs[GLOBAL_SWENABLE]);
            source_audio(48000, 2, 1);
            hdmirx_audio_work(&d.audio_work.work);
            assert(clock_calls == 1 && clock_rate == 6144000 && fifo_writes == 2);
            assert(regs[GLOBAL_SWENABLE] == AUDIO_ENABLE && !d.audio_wait_supported);
        }
        break;
    case 26:
        d.audio_lock = 0;
        irqs = 15;
        sleep_error = -EIO;
        assert(hdmirx_suspend(&dev) == -EIO);
        assert(irqs == 15 && !d.audio_suspended && hotplug == 1);
        assert(d.edid_ready && !d.work_lock);
        sleep_error = 0;
        assert(!hdmirx_suspend(&dev));
        power_error = -EIO;
        assert(hdmirx_resume(&dev) == -EIO && d.audio_suspended && !irqs);
        assert(!d.edid_ready && !d.work_lock);
        assert(!hdmirx_suspend(&dev) && disables == 2);
        power_error = 0;
        assert(!hdmirx_resume(&dev) && irqs == 15 && !d.audio_suspended);
        assert(d.edid_ready && !d.work_lock);
        break;
    case 19:
    case 20:
    case 21: {
        regs[GLOBAL_SWENABLE] = AUDIO_ENABLE | 1U;
        source_audio(0, 2, 1);
        if (scenario == 19) {
            source_audio(768000, 8, 9);
            regs[PKT_2_INT_STATUS] = PKTDEC_ACR_RCV_IRQ;
        } else if (scenario == 20) {
            clock_error = -EIO;
        }
        hdmirx_audio_link(&d, true);
        if (scenario == 19)
            assert(clock_calls == 0 && fifo_writes == 0 && regs[GLOBAL_SWENABLE] == 1);
        else
            assert(clock_calls == 1 && fifo_writes == (scenario == 20 ? 0 : 2));
        clock_error = 0;
        int calls = clock_calls, writes = fifo_writes;
        source_audio(768000, 8, 9);
        regs[PKT_2_INT_STATUS] = PKTDEC_ACR_RCV_IRQ;
        regs[AUDIO_FIFO_STATUS2] = AFIFO_OVERFLOW_ST;
        hdmirx_audio_work(&d.audio_work.work);
        assert(regs[GLOBAL_SWENABLE] == 1 && d.audio_running && d.audio_setup_pending);
        assert(queued_delay == 1000 && clock_calls == calls && fifo_writes == writes);
        assert(d.audio_fs == 44100 && d.audio_channels == 2);
        source_audio(0, 2, 1);
        hdmirx_audio_work(&d.audio_work.work);
        assert(regs[GLOBAL_SWENABLE] == 1 && clock_calls == calls && fifo_writes == writes);
        source_audio(48000, 2, 1);
        regs[PKT_2_INT_STATUS] = 0;
        hdmirx_audio_work(&d.audio_work.work);
        assert(regs[GLOBAL_SWENABLE] == 1 && clock_calls == calls && fifo_writes == writes);
        regs[PKT_2_INT_STATUS] = PKTDEC_ACR_RCV_IRQ;
        hdmirx_audio_work(&d.audio_work.work);
        assert(regs[GLOBAL_SWENABLE] == (AUDIO_ENABLE | 1U));
        assert(!d.audio_setup_pending && d.audio_running && queued_delay == 200);
        assert(clock_calls == calls + 1 && clock_rate == 6144000 && fifo_writes == writes + 2);
        assert(d.audio_channels == 2 && !d.audio_wait_supported);
        source_audio(768000, 8, 9);
        hdmirx_audio_work(&d.audio_work.work);
        expect_pending_at_drain = true;
        cable = false;
        hdmirx_audio_link(&d, false);
        assert(!d.audio_running && !d.audio_setup_pending && !d.audio_wait_supported);
        assert(regs[GLOBAL_SWENABLE] == 1);
        break;
    }
    case 12:
    case 13:
    case 14:
    case 15:
        d.audio_suspended = true;
        d.audio_running = false;
        d.audio_lock = 0;
        if (scenario == 12 || scenario == 15)
            clock_error = -EIO;
        if (scenario == 14)
            power_error = -EINVAL;
        assert(hdmirx_resume(&dev) == (power_error ? power_error : clock_error));
        assert(!d.audio_lock);
        if (power_error) {
            assert(d.audio_suspended && !irqs && !hotplug && !clock_calls && !queued);
            break;
        }
        assert(!d.audio_suspended && irqs == 15 && hotplug == 1);
        assert(clock_calls == 1);
        if (clock_error) {
            assert(!queued && !d.audio_running && !fifo_writes);
            /* Model only the hotplug worker's audio callbacks: always
             * plug out, then plug in only if the 5 V check saw a cable. */
            bool cable_present = scenario == 12;
            d.audio_lock = 1;
            hdmirx_audio_link(&d, false);
            assert(!d.audio_link_ready && d.audio_streaming && drains == 1);
            assert(!queued && !d.audio_running && !d.audio_setup_pending);
            if (cable_present)
                hdmirx_audio_link(&d, true);
            if (!cable_present) {
                clock_error = 0;
                hdmirx_audio_work(&d.audio_work.work);
                assert(!d.audio_link_ready && !d.audio_running && !d.audio_setup_pending);
                assert(d.audio_streaming && !queued && clock_calls == 1);
                assert(!regs[GLOBAL_SWENABLE] && !fifo_writes);
                break;
            }
            assert(d.audio_link_ready && d.audio_setup_pending && drains == 2);
            assert(queued == 1 && queued_delay == 1000 && clock_calls == 2);
            clock_error = 0;
            hdmirx_audio_work(&d.audio_work.work);
            assert(queued == 2 && clock_rate == 5644800);
        } else {
            assert(queued == 1);
        }
        assert(queued_delay == 200 && d.audio_running && fifo_writes == 2);
        assert(regs[GLOBAL_SWENABLE] == AUDIO_ENABLE);
        break;
    default: abort();
    }
    assert(notifications == 0);
    return 0;
}
"""


class AudioHelpers(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.temp = tempfile.TemporaryDirectory(prefix="hdmirx-audio-")
        cls.addClassCleanup(cls.temp.cleanup)
        directory = Path(cls.temp.name)
        cls.binary = directory / "audio-test"
        upstream = additions("backports/0043-hdmirx-audio-v4-2.patch")
        clock = additions("ceralive/0046-hdmirx-audio-clock-errors-and-rates.patch")
        lifecycle = additions("ceralive/0047-hdmirx-audio-worker-lifetime.patch")
        channels = additions("ceralive/0048-hdmirx-audio-channel-routing.patch")
        retry = (ROOT / "ceralive/0063-hdmirx-audio-replug-retry.patch").read_text()
        resume = (ROOT / "ceralive/0064-hdmirx-resume-irqs.patch").read_text()
        replug = (ROOT / "ceralive/0065-hdmirx-replug-rate.patch").read_text()
        baseline = (ROOT / "ceralive/0066-hdmirx-audio-clock-baseline.patch").read_text()
        transport = (ROOT / "ceralive/0067-hdmirx-wait-supported-audio.patch").read_text()
        validity = (ROOT / "ceralive/0068-hdmirx-audio-validity.patch").read_text()
        power = (ROOT / "ceralive/0069-hdmirx-power-order.patch").read_text()
        access = (ROOT / "ceralive/0072-hdmirx-powered-access.patch").read_text()
        snapshots = (ROOT / "ceralive/0061-hdmirx-packet-snapshots.patch").read_text()
        receipts = (ROOT / "ceralive/0073-hdmirx-packet-and-write-receipts.patch").read_text()
        recovery_path = "ceralive/0074-hdmirx-audio-recovery.patch"
        recovery = (ROOT / recovery_path).read_text()
        reconnect = (ROOT / "ceralive/0084-hdmirx-reconnect-xrun.patch").read_text()
        clockless = (ROOT / "ceralive/0086-hdmirx-clockless-open.patch").read_text()
        new_helpers = additions(recovery_path)
        table = re.search(r"\t32000,[^\n]+", clock)
        assert table is not None
        rate_table = "static const int hdmirx_supported_fs[] = {" + table.group() + "};\n"
        if TREE:
            actual = re.search(r"static const int hdmirx_supported_fs\[\] = \{.*?\};",
                               (TREE / DRIVER).read_text(), re.S)
            assert actual is not None
            rate_table = actual.group() + "\n"
        deltas = tuple((ROOT / path).read_text() for path in (
            "ceralive/0046-hdmirx-audio-clock-errors-and-rates.patch",
            "ceralive/0047-hdmirx-audio-worker-lifetime.patch",
            "ceralive/0048-hdmirx-audio-channel-routing.patch",
        ))
        source = PRELUDE + rate_table
        pm = (ROOT / "tests/fixtures/hdmirx-pm-before-0047.c.in").read_text()
        pm_patches = (deltas[1], retry, resume, transport, validity, power, access, recovery)
        for text, name in (
            (upstream, "hdmirx_audio_closest_fs"),
            (upstream, "hdmirx_audio_fs"),
            (new_helpers, "hdmirx_audio_source_fs"),
            (new_helpers, "hdmirx_audio_disable"),
            (clock, "hdmirx_audio_set_fs"),
            (pm, "hdmirx_audio_stop"),
            (channels, "hdmirx_audio_route"),
            (channels, "hdmirx_audio_channels"),
            (upstream, "hdmirx_audio_clk_ppm_inc"),
            (upstream, "hdmirx_audio_clk_adjust"),
            (upstream, "hdmirx_audio_fifo_reinit"),
            (upstream, "hdmirx_audio_setup"),
            (lifecycle, "hdmirx_audio_link"),
            (upstream, "hdmirx_audio_work"),
            (upstream, "hdmirx_audio_hw_params"),
        ):
            patches = ()
            if name in ("hdmirx_audio_channels", "hdmirx_audio_fs"):
                patches = (snapshots, receipts)
            if name == "hdmirx_audio_hw_params":
                patches = (*deltas, transport)
            if name in ("hdmirx_audio_work", "hdmirx_audio_clk_ppm_inc", "hdmirx_audio_setup"):
                patches = deltas
            if name in ("hdmirx_audio_link", "hdmirx_audio_work"):
                patches += (retry,)
            if name == "hdmirx_audio_link":
                patches += (replug,)
            if name == "hdmirx_audio_work":
                patches += (baseline,)
            if name in ("hdmirx_audio_fs", "hdmirx_audio_link", "hdmirx_audio_work"):
                patches += (transport,)
            if name in ("hdmirx_audio_link", "hdmirx_audio_work", "hdmirx_audio_hw_params"):
                patches += (validity,)
            if name == "hdmirx_audio_stop":
                patches = pm_patches
            if name in ("hdmirx_audio_fs", "hdmirx_audio_setup", "hdmirx_audio_link",
                        "hdmirx_audio_work", "hdmirx_audio_hw_params"):
                patches += (recovery,)
            if name in ("hdmirx_audio_link", "hdmirx_audio_stop", "hdmirx_audio_work"):
                patches += (reconnect,)
            if name == "hdmirx_audio_hw_params":
                patches += (clockless,)
            helper = function((TREE / DRIVER).read_text() if TREE else text, name,
                              () if TREE else patches)
            source += helper.replace("void *data,", "void *data __attribute__((unused)),") + "\n"
        for name in ("hdmirx_enable_irq", "hdmirx_resume", "hdmirx_suspend"):
            source += function((TREE / DRIVER).read_text() if TREE else pm, name,
                               () if TREE else pm_patches) + "\n"
        # Compile the shutdown body without the unused codec argument, and
        # only the audio critical section of remove, before codec unregister.
        if TREE:
            driver = (TREE / DRIVER).read_text()
            shutdown = function(driver, "hdmirx_audio_shutdown")
            remove = function(driver, "hdmirx_remove")
        else:
            shutdown = function(upstream, "hdmirx_audio_shutdown",
                                (*deltas, validity, recovery, reconnect))
            remove_hunk = deltas[1].split("@@ static void hdmirx_remove(", 1)[1]
            remove = "\n".join(line[1:] for line in remove_hunk.splitlines()[1:]
                               if line.startswith((" ", "+")))
        assert shutdown.index("audio_streaming, false") < shutdown.index("hdmirx_audio_stop(")
        start = remove.index("mutex_lock(&hdmirx_dev->audio_lock)")
        end = remove.index("if (hdmirx_dev->audio_pdev)")
        assert start < remove.index("audio_removing = true") < remove.index("hdmirx_audio_stop(")
        assert remove.index("hdmirx_audio_stop(") < end < remove.index("platform_device_unregister(")
        source += "static void shutdown_audio(struct device *dev)\n" + shutdown[shutdown.index("{"):]
        source += "\nstatic void remove_audio(struct snps_hdmirx_dev *hdmirx_dev)\n{\n"
        source += remove[start:end] + "}\n"
        source += HOTPLUG
        if TREE:
            source += function(driver, "hdmirx_delayed_work_hotplug")
        else:
            source += r"""
static void hdmirx_delayed_work_hotplug(struct work_struct *work)
{
    struct snps_hdmirx_dev *d = container_of(work, struct snps_hdmirx_dev,
                                             delayed_work_hotplug.work);
    mutex_lock(&d->work_lock);
    hdmirx_plugout(d);
    if (cable)
        hdmirx_plugin(d);
    mutex_unlock(&d->work_lock);
}
"""
        program = directory / "audio-test.c"
        program.write_text(source + MAIN)
        subprocess.run(["cc", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
                        str(program), "-o", str(cls.binary)], check=True)

    def run_case(self, case: int) -> None:
        subprocess.run([str(self.binary), str(case)], check=True)

    def test_refused_clock_preserves_state(self) -> None:
        self.run_case(0)

    def test_success_publishes_real_clock(self) -> None:
        self.run_case(1)

    def test_invalid_rates_never_reach_clock(self) -> None:
        self.run_case(2)

    def test_acr_byte_order_recovers_both_rates(self) -> None:
        self.run_case(3)

    def test_disarm_precedes_synchronous_drain(self) -> None:
        self.run_case(4)

    def test_multichannel_to_stereo_clears_override(self) -> None:
        self.run_case(5)

    def test_open_stream_adopts_live_rate_changes_and_resets_fifo(self) -> None:
        self.run_case(6)

    def test_open_stream_reroutes_live_channel_changes_and_resets_fifo(self) -> None:
        self.run_case(7)

    def test_non_pcm_ignores_coding_type_but_backs_off_on_hbr_rate(self) -> None:
        self.run_case(8)

    def test_fifo_faults_reset_even_with_invalid_rate_and_keep_worker_armed(self) -> None:
        self.run_case(9)

    def test_replug_retries_full_setup_before_fifo_tracking(self) -> None:
        self.run_case(10)

    def test_cancel_prevents_retry_or_stale_work_rearming(self) -> None:
        self.run_case(11)

    def test_resume_audio_refusal_restores_irqs_and_hotplug_recovery(self) -> None:
        self.run_case(12)

    def test_resume_success_starts_normal_tracking(self) -> None:
        self.run_case(13)

    def test_controller_failure_keeps_irqs_off(self) -> None:
        self.run_case(14)

    def test_resume_refusal_without_cable_keeps_capture_idle(self) -> None:
        self.run_case(15)

    def test_reconnect_uses_new_rate_before_enabling_audio(self) -> None:
        self.run_case(16)

    def test_reconnect_ignores_cached_or_invalid_rate(self) -> None:
        self.run_case(17)

    def test_clock_steering_needs_a_baseline_after_setup_and_fifo_reset(self) -> None:
        self.run_case(18)

    def test_reconnect_waits_out_hbr_then_recovers_pcm(self) -> None:
        self.run_case(19)

    def test_hbr_during_clock_retry_does_not_enable_old_rate(self) -> None:
        self.run_case(20)

    def test_hbr_after_fallback_disables_only_audio(self) -> None:
        self.run_case(21)

    def test_empty_fifo_invalidates_baseline_even_without_clock(self) -> None:
        self.run_case(22)

    def test_pcm_reconfiguration_preserves_confirmed_transport_wait(self) -> None:
        self.run_case(23)

    def test_successful_resume_without_cable_stays_idle(self) -> None:
        self.run_case(24)

    def test_resume_with_unsupported_replacement_stays_idle(self) -> None:
        self.run_case(25)

    def test_power_failure_does_not_nest_irq_disables(self) -> None:
        self.run_case(26)

    def test_first_open_waits_for_confirmed_pcm_not_cached_channels(self) -> None:
        self.run_case(27)

    def test_first_open_clock_refusal_and_missing_packet_retry(self) -> None:
        self.run_case(28)

    def test_reconfigure_refusal_disables_old_stream_until_retry(self) -> None:
        self.run_case(29)

    def test_fifo_fault_resets_trend_even_on_same_rate_refusal(self) -> None:
        self.run_case(30)

    def test_i2s_enable_nested_inside_audio_across_close_reopen(self) -> None:
        self.run_case(31)

    def test_pre_suspend_hbr_survives_rediscovery_and_refused_pcm(self) -> None:
        self.run_case(32)

    def test_retained_capture_realigns_once_after_stable_return_not_loss(self) -> None:
        self.run_case(33)

    def test_retry_waits_for_audio_and_loss_reconfigure_remove_cancel_xrun(self) -> None:
        self.run_case(34)

    def test_hbr_to_pcm_without_unplug_realigns_once_after_stable_ticks(self) -> None:
        self.run_case(35)

    def test_shutdown_cancels_request_queued_during_receiver_drain(self) -> None:
        self.run_case(36)

    def test_signal_returns_with_5v_and_pcm_retained_without_hotplug(self) -> None:
        self.run_case(37)

    def test_no_link_probe_close_and_retained_open_receive_on_arrival(self) -> None:
        self.run_case(38)

    def test_no_link_does_not_override_removal_or_suspend(self) -> None:
        self.run_case(39)

    def test_initial_5v_without_lock_recovers_without_another_plug(self) -> None:
        self.run_case(40)

    def test_canonical_trailing_context_is_valid_mailbox(self) -> None:
        subprocess.run(["git", "apply", "--numstat",
                        str(ROOT / "patches/0044-hdmirx-audio-v4-3.patch")],
                       check=True, capture_output=True)


def verify_applied_tree(tree: Path) -> None:
    source = (tree / DRIVER).read_text()
    codec = (tree / "sound/soc/codecs/hdmi-codec.c").read_text()
    hooks = "\n".join((
        function(source, "hdmirx_hook_capture_xrun"),
        function(codec, "hdmi_codec_capture_xrun"),
        function(codec, "hdmi_codec_startup"),
        function(codec, "hdmi_codec_shutdown"),
    ))
    fixture = (ROOT / "tests/fixtures/hdmi-codec-xrun.c.in").read_text()
    with tempfile.TemporaryDirectory(prefix="codec-xrun-") as tmp:
        binary = Path(tmp) / "codec-test"
        subprocess.run(["cc", "-std=gnu11", "-Wall", "-Wextra", "-Werror",
                        "-x", "c", "-", "-o", str(binary)],
                       input=fixture.replace("/* DRIVER */", hooks), text=True, check=True)
        subprocess.run([str(binary)], check=True)
    plugin = function(source, "hdmirx_plugin")
    assert plugin.index("PKTDEC_ACR_RCV_CLEAR") < plugin.index("hdmirx_hpd_ctrl(")
    assert plugin.index("PKTDEC_AUDIF_RCV_CLEAR") < plugin.index("hdmirx_hpd_ctrl(")
    remove = function(source, "hdmirx_remove")
    assert remove.index("audio_removing = true") < remove.index("hdmirx_audio_stop(")
    assert remove.index("hdmirx_audio_stop(") < remove.index("platform_device_unregister(")
    edid = function(source, "hdmirx_set_edid")
    probe = function(source, "hdmirx_probe")
    assert probe.index("hdmirx_register_cec(") < probe.index("edid_ready = true")
    assert edid.index("mutex_lock(&hdmirx_dev->work_lock)") < edid.index("!hdmirx_dev->edid_ready")
    assert edid.index("!hdmirx_dev->edid_ready") < edid.index("hdmirx_write_edid(")
    assert remove.index("scoped_guard(mutex, &hdmirx_dev->work_lock)") < remove.index("edid_ready = false")
    assert remove.index("edid_ready = false") < remove.index("snps_hdmirx_cec_unregister(")
    assert edid.index("return -EBUSY") < edid.index("hdmirx_audio_link(")
    assert edid.index("hdmirx_audio_link(") < edid.index("disable_irq(")
    worker = function(source, "hdmirx_audio_work")
    assert "mutex_lock(" not in worker and "plugged_cb" not in worker
    assert worker.index("audio_running") < worker.index("hdmirx_audio_source_fs(")
    assert "if (READ_ONCE(hdmirx_dev->audio_running))" in worker
    assert "clk_set_rate(" not in worker
    assert "snd_pcm_stop_xrun" not in worker
    assert ".hook_capture_xrun = hdmirx_hook_capture_xrun" in source
    assert ".capture_xrun = 1" in function(source, "hdmirx_register_audio_device")
    assert "ret = hdmirx_audio_setup(" in function(source, "hdmirx_audio_hw_params")
    assert "ret = hdmirx_audio_setup(" in function(source, "hdmirx_resume")
    dts = tree / "arch/arm64/boot/dts/rockchip"
    card = (dts / "rk3588-extra.dtsi").read_text()
    assert 'simple-audio-card,name = "RK3588 HDMI-IN";' in card
    assert 'sound-dai = <&hdmi_receiver 0>;' in card
    for board in ("rk3588-rock-5b.dtsi", "rk3588-orangepi-5-plus.dts"):
        text = (dts / board).read_text()
        for node in ("hdmi_receiver_sound", "i2s7_8ch"):
            assert re.search(r"&" + node + r'\s*\{\s*status = "okay";\s*\};', text)


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--tree":
        TREE = Path(sys.argv[2])
        verify_applied_tree(TREE)
        sys.argv = sys.argv[:1]
    unittest.main()
