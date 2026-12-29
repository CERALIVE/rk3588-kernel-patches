# RK3588 HDMI stereo capture start (PARTIAL)

`0083` closes a start condition in Linux v7.2. It does not establish
the cause of the historical Orange Pi 5 Plus recording.

## Two FIFOs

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

`0083` reads volatile CLR and RXFIFOLR while RX is stopped. A clean
start needs no write. A dirty start gets one RX clear. Each atomic poll
has a 150 us budget. A read/write error or timeout fails the trigger
and ASoC rolls back the component. No RXDR reads or sample edits.
This does not detect a right slot arriving first into an empty FIFO,
a midstream fault, or an upstream reversal. The fixture injects residue,
not a hardware clock failure. Run `bash tests/i2s-rx-start.sh TREE` on
the applied kernel tree.

## Bounded comparison for a separate board session (not run)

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
