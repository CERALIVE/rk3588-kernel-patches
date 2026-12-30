# RK3588 HDMI stereo capture start (PARTIAL)

The active series uses `0084` for a retained stream and `0085` for
stop followed by a new start. `0083` is retired. Neither active fix
has been confirmed on this board.

## Capture across clock loss (0084, revised hardware check pending)

On the Orange Pi, the HDMIIN source had a zero suspend timeout. With no
clients its PipeWire node could say idle while ALSA remained RUNNING.
One disconnect kept the same trigger time (67.775599077) through return.
Opening a new recording is not proof that the PCM restarted.

In sixteen historical PipeWire tone captures, four of seven consistent
with retained PCM had a one-sample skew and none of nine fresh starts did.
Three skewed recordings had unequal levels and confirmed reversed sides.
Equal content on the fourth proves skew, not channel identity. These are
not independent trials or a measurement at the I2S pins.

`hdmirx_audio_link(false)` stops receiver audio, not the CPU DAI. On
return the receiver can restore its clocks while I2S7 and DMA continue
from the previous word phase. Neither a trigger check nor ALSA prepare
runs automatically. A one-word slip is consistent with this, not proven.

The first combined trial still reversed on four of ten retained PipeWire
returns and the first direct ALSA return. The hardware trigger did not
change. Reopening only capture corrected all five. That sample evidence
does not establish which callbacks ran.

With 5 V present, `process_signal_change()` can schedule resolution work
that restores lock without entering `hdmirx_audio_link()` at all.
Previously, the worker only checked lock after recovery was already armed.
It now watches lock transitions before the missing-rate and FIFO-fault
exits. A sampled loss after lock arms recovery even if hotplug never runs.
Loss and return entirely between worker observations may escape detection.

`0084` also arms when a configured capture survives link loss or when deferred
audio setup succeeds. This includes return to PCM after an unsupported
high-bitrate audio format stopped I2S without a cable change. Two
consecutive receiver worker observations must show lock, a valid recovered
rate matching the configured rate, unchanged routing and nonempty FIFO
without a FIFO fault. Setup retries and unstable ticks break the sequence.
The receiver queues one codec-owned request, never an ALSA call from its
clock worker. Stop drains that worker, then cancels the request. Shutdown
detaches the pointer before the codec releases the substream.

`snd_pcm_stop_xrun()` takes the PCM lock and stops a running stream and
its linked peers. This intentionally interrupts capture. The client must
prepare and restart it. PipeWire's ALSA node handles this for `pipewiresrc`;
direct `alsasrc` prepares and retries its read. Failed recovery or a client
that does not recover can leave silence. Samples before detection can
still have the wrong phase. There is no channel remapping or automatic
retry loop. Deploy receiver and codec together, not one module alone.

For diagnosis, filter the kernel journal for `rxpcm`. The messages are
rate limited. FIFO snapshots stop after four initial ticks or six per
lock transition. Check hook installation, explicit link callbacks, sampled
lock, recovery arm, rate, FIFO, queue result and PCM state around XRUN.
A successful queue is not proof of a restart. A fast client may have
already prepared again by the second state sample. Verify trigger time,
hardware progress and post-restart stereo independently.

## Pending clear after stop (0085, hardware pending)

Tim Surber's `6a4f9e7cf13e` in v7.4 avoids resetting
an externally clocked I2S controller when STOP cannot complete its clear.
PREPARE waits up to 100 ms for clear. This fits the zero-pointer starts
after stop with no clock, but cannot repair a PCM that never stopped.
`0083` instead waited in the trigger with 150 us polls, which can expire
without that clock. Stock and `0083` each had zero swaps in twelve fresh
opens. Do not treat `0083` as a prerequisite or a demonstrated remedy.

Run `bash tests/i2s-clock-return.sh TREE` against the applied driver.
The model checks a missing bit clock at STOP, return after 11 ms,
timeout and later recovery, direction masks and provider reset.
On hardware, close a capture after removing audio, try one open with
no clock, then restore audio and check two new opens. A timeout with
no clock is expected if clear is pending. Once the clock returns, require
an advancing hardware pointer and real audio, not just a RUNNING label.

### Retained-open comparison

Hold `0085` constant when isolating `0084`. A combined run against stock
cannot attribute an improvement to either change alone. For each, use
eight returns at most with the independent stereo source below. Keep the
same PipeWire owner and PCM open through loss. Record trigger time, owner,
hardware pointer and active links before, during and after loss. Reject
a fresh open as a retained trial. Trace receiver link calls, clock recovery,
XRUN, I2S stop and start. Require no XRUN request on loss, one on stable
return, a new trigger time, advancing samples and LR at zero relative lag
after recovery. Measure the interruption and score pre-recovery samples
separately. Repeat with direct ALSA and a continuous client. Include a
no-loss control, a close during loss and PCM to high-bitrate audio to PCM
without unplugging. The last case should restart only after stable PCM,
never while the unsupported format is present. Stop on a stalled pointer, a
second recovery request, persistent skew or no progress within ten seconds.
Do not use the fresh-open loop below as a substitute.

## Two FIFOs (historical v7.2 baseline)

`0044` and `0045` connect the HDMI receiver to I2S7 on Orange Pi.
The receiver supplies bit and frame clocks. Its `hdmirx_audio_setup()`
and recovery worker reset the **receiver** FIFO. `0074` orders the
global and serial enables. Neither flushes the I2S7 receive FIFO.

`rk3588-extra.dtsi` gives `fddf8000.i2s` only RX DMA (DMAC2 request 21)
and `rx-m` reset. In `sound/soc/rockchip/rockchip_i2s_tdm.c`,
`rockchip_snd_rxctrl()` disables requests on stop, then
`rockchip_snd_xfer_clear()` stops transfer, waits 150 us, requests
clear and polls ten times. The fallback pulses reset without checking
the result or FIFO level. Its warning can also fire on the final
iteration even if that read succeeded. A warning is not proof of residue.

The simple card uses the default `soc_pcm_trigger()` order: link,
component, DAI. `sound/core/pcm_dmaengine.c` submits the cyclic buffer
and issues DMA before the DAI opens requests. The original DAI enabled
requests then started RX without checking the previous clear. At S32_LE
stereo each RXDR access is one word, not one frame. The 16-word request
threshold and eight-word maximum burst do not repair odd parity. A stale
word before L0,R0,L1,R1 gives (stale,L0),(R0,L1),(R1,L2). After the
prefix that looks like a lost first word, not a simple channel swap.

Archived `0083` reads volatile CLR and RXFIFOLR while RX is stopped. A clean
start needs no write. A dirty start gets one RX clear. Each atomic poll
has a 150 us budget. A read/write error or timeout fails the trigger
and ASoC rolls back the component. No RXDR reads or sample edits.
This does not detect a right slot arriving first into an empty FIFO,
a midstream fault, or an upstream reversal. The fixture injects residue,
not a hardware clock failure. `bash tests/i2s-archived-start.sh TREE v7.2`
replays the unchanged fixture against a private copy of that experiment.

## Historical fresh-open comparison procedure

1. Compare otherwise identical kernels before and after `0083`. Keep
   1080p59.94 and a repeating stereo 48 kHz S16 source with independent
   deterministic samples per side. Save the reference and PC output.
   Check the scorer with original, exchanged and one-word-shifted copies.
2. Per kernel use at most three HDMI acquisitions, four fresh direct
   opens each. Keep playback continuous between opens. Between acquisitions
   stop capture, drop HDMI until no signal, restore it and verify lock
   within ten seconds. Never displace another PCM owner. Log the kernel
   build, monotonic times, PCM parameters, pointer progress and I2S
   warnings. For localization trace CLR, RXFIFOLR and DMACR at the trigger
   with the same instrumentation on both kernels. Never sample RXDR.
3. Use a new output directory and unique trial number per open. Require
   closed PCM before and after. Abort the series on timeout, no progress,
   ownership conflict or short output. Preserve every failure.

   ```sh
   timeout -k 2s 10s gst-launch-1.0 -m alsasrc device=hw:CARD=HDMIIN \
     slave-method=none provide-clock=true buffer-time=200000 latency-time=10000 \
     ! audio/x-raw,format=S32LE,channels=2,rate=48000,layout=interleaved \
     ! audiobuffersplit output-buffer-duration=1/10 gapless=false \
     ! identity eos-after=51 ! filesink location="direct-${trial:?}.pcm"
   ```

4. Require 1,920,000 bytes per file. Align to the repeating reference
   scaled by 65536 at **word** resolution. Record start parity and all
   mismatches. Keep startup silence separate. In each acquisition also
   compare one five-second ALSA engine capture and one PipeWire engine
   capture with simultaneous raw PipeWire reader, each bounded to ten
   seconds plus five seconds for Stop. Verify FL and FR links and the
   actual PCM owner. Score both channel assignments and relative lags
   -1, 0, +1 in 2048-frame windows for converted and decoded output.
   Flag ties or silence, never count them as passes.
5. Stop at the first reversal and preserve all stages. Separate direct
   opens are controls, not simultaneous observations. An odd pre-start
   level plus a matching direct rotation would support this mechanism.
   A clean pre-start FIFO with a rotation needs a wire or serial-slot
   witness and a same-open DMA buffer comparison. Clean runs alone do
   not localize an intermittent failure.
