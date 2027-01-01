# Rebase ledger — CeraLive target `v7.1.7` → `v7.2`

## USB camera configuration

January 1, 2027. First-party draft `0089` keeps the intended pause before
camera class requests but replaces the 100 ms sleep in `uvc_probe()`.

* `include/linux/usb/quirks.h` and `drivers/usb/core/usb.h`: reserve bit 20
  and name the chosen 50 ms interval. USB does not require a host pause.
* `quirks.c` and `kernel-parameters.txt`: add `s` for explicit matches and
  select VideoControl protocols 0 and 1 automatically. The interface table
  runs after device flags, so `s` cannot turn off an interface match.
* `message.c`: wait after successful configuration, not after a failed
  request, unconfiguration or simple rebind.
* `hub.c`: save only the delay bit before port initialization. Restore it
  after verifying the descriptors, even if the device is unconfigured.
  Wait only when restoring a configuration succeeds. Replaying the whole
  interface table could restore a Logitech flag cleared by uvcvideo.

`tests/usb-camera-config.sh` replaces the per-probe expectation with one
pause per configuration or reset restoration and none on driver hand-back.
This does not change `usb_reset_configuration()` or plain resume.

## HDMI receiver lifetime and delivery

First-party changes, December 28, 2026. Each is a separate source patch.

* `0060`: A resolution worker can schedule hotplug recovery and both
  workers depend on the HDMI interrupt during setup. Disable and drain
  hotplug first so the resolution worker cannot restart it. Drain mode
  changes before masking completion interrupts or unregistering CEC.
  Start with both workers disabled and reopen them on probe and resume
  after enabling the HDMI and DMA interrupts. Do not hold a worker's
  mutex while waiting. Normal stream stop is a separate path.
  Use `system_dfl_wq` for EDID changes as well as cable detection,
  retries and initial detection. Linux only guarantees non-reentrant
  execution of the same work item on the same queue. The EDID delay
  remains one second.
* `0061`: Reading the header selects a packet snapshot. Hold the raw
  register lock through the last body read for AVI, audio clock recovery
  and audio channel information. Keep parsing outside the lock.
* `0062`: Match a fresh RGB AVI packet, or its HDMI vendor code when
  the AVI code is zero, to the timing table, measured and applied signal.
  Keep the two-frame wait during startup. Only after 30 clean completions
  remove the extra wait, retaining unlocked-frame rejection. Restore the
  wait on faults or stop. The applied and measured clocks must agree
  within one 4 kHz step. Allow 50 ppm plus that step against the nominal
  or permitted fractional rate. An independent source measured 593.976 MHz
  at 4K60, about 40 ppm below nominal. A fixed one-step nominal limit
  excluded it. Horizontal totals can round to adjacent multiples of four.
  Neither timing nor resolution alone authorizes this path.

`tests/hdmirx-shutdown.sh` exercises work cancellation, requeue and resume
with a deterministic scheduler model. `tests/hdmirx-dma.sh` checks packet
selection, clock and color exclusions, startup and live failures. Both
compile helpers from the applied tree. This is not hardware qualification.
In particular, the scope is progressive 8-bit RGB, not deep color or YCbCr.
Verify suspend, remove during signal changes, high-rate input, audio
and reconnect on the combined kernel before claiming hardware recovery.

## HDMI live size confirmation

First-party `0059`, December 27, 2026. During a 1080p interruption DMA
reported 1280×1080 for about one frame. The old width, height and porch
checks accepted it. During streaming, a valid size different from the
applied size must now repeat after a frame interval (bounded to 10 to
50 ms, plus scheduler slack). The query can make two such waits. A return
to the applied size is immediate. An invalid timing clears the candidate
and uses the original invalid-timing retry path. Loss of lock during the
new wait returns `ENOLCK`. Repeated churn returns `ERANGE`.

This affects timing queries only. No size is fabricated, no DMA validation
is disabled and no missed frame is reconstructed. The steady capture stall
is a separate open problem. The changed kernel still needs physical checks
for live queries during a gap, real mode changes, unplug and reconnect.

## HDMI-RX audio recovery on v7.2 (2026-12-28)

Keep `0047` (worker lifetime) and `0048` (channel routing) unchanged.
The two later fixes apply after `0062` and can be reviewed separately.

* `0063`, device state and stop: the worker owns pending setup while armed. Clear
  it only after disarming and synchronously draining the worker.
* `0063`, link and worker: a ready link with active capture arms work even on
  clock refusal. Retry full setup at most once per second, not FIFO
  steering on a disabled path. Success resumes the normal 200 ms tick.
* `0064`, resume: only successful setup starts tracking directly. Restore CEC and
  receiver IRQs before returning the audio error so the normal 110 ms
  hotplug check can rediscover the source. Keep controller errors fatal.

Splitting these changes out of the draft leaves the applied v7.2 tree
unchanged. No imported payload, kernel pin or hardware qualification changed.

Subsequent first-party changes alter the driver:

* `0065` clears only the ACR receipt before raising HPD. A new valid
  packet supplies the first reconnect rate instead of waiting for the
  worker. A cached body or unusable packet leaves the fallback unchanged.
* `0066` uses the first nonzero FIFO reading as a baseline, not an
  increase from zero. Existing thresholds and correction sizes still
  apply once a trend is available.
* `0067` distinguishes received 768 kHz transport (within 2 kHz) from
  missing clock data at reconnect and in the worker. Keep audio off
  through packet gaps until a supported rate permits full setup. Drain
  before clearing this state on disconnect. This does not change video
  enable bits or add support for decoding compressed audio.

* `0068`: Require a received clock packet before adopting a recovered rate
  on retry, FIFO recovery or ordinary tracking. An empty FIFO clears its
  baseline even without a valid rate. Keep the unsupported transport wait
  across PCM reconfiguration and check cable presence before resume setup.
* `0069`: Roll back a failed sleep transition. Do not nest work and IRQ
  disables after failed controller resume. Clear PHY status before waking
  the waiter and serialize EDID access with the CEC adapter's lifetime.
* `0070`: Mark a damaged frame as an error on completion, even if the
  fault arrived before the idle interrupt. Preserve buffer rotation.
  Require both buffers and a live clock within one tick of the configured
  rate throughout qualification and delivery.
* `0071`: While DMA runs, require a sequence advance before accepting a
  changed size. A real mode change can stop DMA for reconfiguration.
  Recheck lock on retries and reject zero totals before division.
* `0072`: Close EDID before powering down. Reopen only after controller
  setup. Fence register access and avoid disabling clocks and interrupts
  twice on removal after a failed resume.
* `0073`: Clear the audio InfoFrame receipt alongside ACR on reconnect.
  Use stereo until current channel metadata arrives (RK3588 TRM Part 2,
  `PKT_2_INT_STATUS` bit 13). Mask and drain a timed-out PHY write and
  refuse subsequent writes until the next PHY reset.
* `0062` formatting: align both DMA constants with the preceding definitions
  at column 57. Refresh the C file index lines in `0060` through `0062` and
  `0068` through `0073` to describe the actual intermediate files. No values
  or control flow change. The original `0047` and `0048` payloads remain intact.
* `0074`: Separate missing clock data from confirmed unsupported transport
  through first open and resume. Disable I2S before global audio, enable
  global audio first on setup, and reset the FIFO at the retained clock
  after a failed rate change.
* `0075`: Associate errors with the first eligible frame, acknowledge sampled
  interrupts, check live AVI data and drain the handler on stop timeout.
* `0076`: Validate the link generation, negotiated layout and buffer sizes at
  stream start. Choose the default color matrix from the measured height.
* `0077`: Use the reset provider's assert and deassert operations. Reject
  partial PHY setup, bound retries, restart lock counting after reset and
  keep an empty EDID disabled.
* `0078`: Hold the video device's state until final close, unwind allocation
  failures and replay CEC adapter state before enabling interrupts.
* `0079`: Schedule first discovery even without another interrupt. Treat
  missing timer completion or loss of lock during settling as a failed
  acquisition. Recheck signal before returning to normal interrupts.
* `0080`: Update the shared enable register under one lock. Clear only
  the AVI receipt in its interrupt handler, not the audio receipts.
* `0081`: Derive NV24 chroma stride from the padded luma stride. Validate
  live color range changes in a worker before notifying clients.
* `0082` (revised December 30): After two retries with 5 V present,
  handle a lost lock (`-ENOLCK`) like a timeout (`-ENOLINK`). Keep HPD
  high, arm lock interrupts and restore two retries for the next signal.
  If lock is already high at first arm, queue one 50 ms check, not a
  poll. Timer and PHY setup failures still stop after two retries.
  `tests/test-link-recovery.sh` checks these paths on the applied driver.
* `0083` (December 29, retired December 30): In the Rockchip I2S/TDM driver, wait for RX clear,
  flush a nonempty FIFO once and verify zero level. Propagate errors from
  the independent capture trigger before enabling DMA requests. Leave
  playback, shared-clock starts and HDMI codec routing unchanged.
* `0084` (December 30): Give opted-in capture providers a codec-owned
  XRUN work item. Arm on link return with a configured stream or after
  successful deferred setup, including PCM return without unplug. Wait
  for two clean audio observations, then queue once. Drain receiver
  work before cancelling the request and releasing the stream pointer.
  This does not change I2S STOP, PREPARE or START.
  S30 revision: sample lock before worker early exits. Resolution work
  can restore the signal with 5 V retained and no audio link callback.
  Trace link, sampled edges, bounded FIFO observations and codec XRUN.
* `0085` (December 30): Tim Surber's mainline `6a4f9e7cf13e` leaves a
  consumer clear pending at STOP and waits in PREPARE. The first two
  hunks apply unchanged. The last uses five context-only tab adjustments
  for the v7.2 DAI operations table. The added prepare line is unchanged.
  This is separate from the retained capture case. See [the two
  scenarios](I2S-RX-START.md).
* `0086`: Supersede only the no-link rejection in `0047`. Drain the old
  request before remembering a new rate, without scheduling clock work
  on an absent input. Arm `0084` if power is present before lock.
* `0088`: Report an isolated CED interrupt as a buffer error when all
  three signal locks hold. Leave clock-change IRQs and unplug alone.
  See [the qualification procedure](HDMIRX-CED.md).
* `0087`: Keep the imported `0085` intact. After the bounded clear wait,
  allow receive-only consumers to defer hardware start until RX clear
  completes. Serialize the decision with STOP and drain before power-off.

The helper tests simulate the packet and FIFO registers. They do not
qualify physical reconnection, suspend or long-term synchronization.

## Type-C port 0 review revision on v7.2 (2026-12-16)

First-party draft `0053` keeps the same controller match and zero-delay
idle policy. The `core.h`, `drd.c` and `core.c` request and worker hunks
preserve the distinction between an attached peripheral and the idle
device default under the role lock. Only the former takes an attachment
reference, before the same-mode return. The removal hunks drain work,
release attachment and outstanding IRQ references, and skip port, event
buffer, SUSPHY (`gadget.c`) and core hardware cleanup after failed resume.
The worker error hunk clears the PM error only when the controller is
suspended. A later request can then resume normally. Removal still checks
its own resume result. The applied-tree fixture checks replug recovery
and both removal outcomes; this is not board evidence.

## FUSB302 RX on v7.2 (2026-12-16)

Apply `0054` through `0058` together. The posted 1/6 and 3/6 remove
lines from a newer SOP' receive path. A context-only rule cannot remove
those deletions. `0054` supplies their preimages with an impossible
masked token and a no-op disable. It never enables cable traffic.
`0055` through `0057` preserve the imported payloads. The generator's
existing final-context count repair applies to 2/6.

`0058` removes the temporary dispatch, helper and token, retaining only
the SOP token and mask. It also carries these tested local changes:

* [Retry budget](https://lore.kernel.org/r/sashiko-outbox-237193@kernel.org):
  clear on reset and exhaustion so a new interrupt gets a fresh budget.
* Disable delayed work synchronously on probe unwind, removal and suspend
  to prevent requeue. Enable on resume before checking an active receiver.
* [Startup](https://lore.kernel.org/r/sashiko-outbox-237197@kernel.org):
  read stale GCRCSENT before the final empty check to shorten the gap to
  automatic replies. Turn those replies off if interrupt setup fails.
  If the final drain is busy, queue a recheck only after successful enable
  rather than flush packets the partner already considers delivered.
  A busy transition itself can still force a flush. One status bit cannot
  distinguish multiple unacknowledged packets or fragments mixed with new data.

`scripts/apply.sh` runs `tests/fusb302-rx.sh` against pinned and applied
workers. The original leaves Source_Capabilities unread when three frames
share two flags. The applied worker must deliver all three in order.
The register model does not simulate wire timing or qualify a board.

## Audio-stack adaptation on the same base — 2026-09-05

The kernel pin remains unchanged. Audio v4 replaces `0005`/`0006`/`0017`;
their files are archived, with decisions in UPSTREAM-STATUS.md. The obsolete
R1 rule for 0005 is removed. All four canonical v4 payloads apply without a
context re-anchor after the retained series.

The first full git-am gate exposed canonical extraction's stripped final blank
context line in v4 3/4. The source bytes stay untouched; the generator now repairs
only a one-context-line deficit in the final lore hunk's counts. The old/new
counts change from 6/7 to 5/6, with no added/removed payload change. A permanent
mailbox parse regression test covers the actual 0044 output.

`0026` is first-party and its **runtime payload is preserved**. Its first hunk
added a raw-lock line inside 0017's lock-order comment; that comment no longer
exists, so the comment-only hunk is removed. Its initializer hunk's three context
lines now name `phy_rw_lock`, `stream_lock`, and `work_lock` instead of
`work_lock`, `audio_lock`, and `audio_work_armed`. Every `raw_spinlock_t`,
`guard(raw_spinlock_irqsave)`, and `raw_spin_lock_init` change remains identical.
This is a comment/context adaptation to the new audio stack, not a weakened
hardirq fix. `0048` supplies 0005's former AVI-change IRQ constant so `0041`
continues to compile without changing that member's payload.

The original base-bump ledger follows; its counts describe that earlier bump.

This ledger records the move of the CeraLive RK3588 series from `v7.1.7` to
`v7.2`. The lane-scoped conflict law in `AGENTS.md` and `README.md` was amended
before any patch content changed.

| | |
|---|---|
| Previous base | `v7.1.7` = `c7ba9d6de43e9d9bd755b1f3c19501a38898c6b6` |
| **This base** | **`v7.2`**, tag object `237a1c39e8dfd3e1c6f1f023eea37a48ec04cc63`, commit `8d3ae59288f1e7d58d76558a6ee96d533bc5019f` |
| Rules file | [`rebase/v7.2.rules`](../rebase/v7.2.rules) |
| Active series | 22 members; slot total remains 27 |
| Retirement in this bump | `0007`, because `8d4346ecd495` is in `v7.2` |
| Result | **all 22 active members apply; `git am` exit 0; all post-apply assertions pass** |

## The lane-scoped rule

`rebase/*.rules` may alter context only, for every lane. At a base bump a
`ceralive/` patch may be revised in place to preserve its documented intent, but
each changed hunk is ledgered below. An `upstream/` or `backports/` payload is
never revised: behavioural drift there needs a fresh-ordinal `ceralive/` fixup or
the rebase stops. No such fixup or stop was needed at `v7.2`.

The boundary is enforced by `build-series.py`, which rejects a rule that resolves
to an added or removed line, and by `verify-payload-parity.py`, which compares the
generated payload with the current source-lane payload byte-for-byte.

## Human disposition table

The rc values are from sequential prefix-state probes. For each ordinal, the
final text of all preceding active members was already applied. The preimage is
the generated patch from `origin/main`, not a raw source-lane file.

| Ordinal | Lane | Verdict | pre fwd | pre rev | post fwd | Rule / revision | Finding |
|---|---|---:|---:|---:|---:|---|---|
| `0001` | upstream | KEEP | 0 | 1 | 0 | R1 | Existing RKVDEC1 context re-anchor remains necessary and sufficient. |
| `0002` | upstream | KEEP | 0 | 1 | 0 | — | Applies unchanged; `system_unbound_wq` remains declared at v7.2. |
| `0003` | upstream | KEEP | 0 | 1 | 0 | — | Applies unchanged. |
| `0005` | upstream | KEEP | 0 | 1 | 0 | R2 | Existing private-struct context re-anchor remains sufficient. |
| `0006` | ceralive | KEEP | 0 | 1 | 0 | — | HDMI-output/pinctrl DT churn does not overlap the HDMI-RX card hunks. |
| `0007` | retired | RETIRE | 1 | 0 | — | — | Reverse-applies because `8d4346ecd495` is already in the base. |
| `0008` | ceralive | KEEP | 0 | 1 | 0 | — | Applies unchanged. |
| `0009` | ceralive | ADAPT | 1 | 1 | 0 | A9.1–A9.7 | Revised in place for the modular system heap while preserving the uncached-heap contract. |
| `0010` | backports | KEEP | 0 | 1 | 0 | — | SSC refactoring changes neighbouring code only; posting applies unchanged. |
| `0011` | backports | KEEP | 0 | 1 | 0 | — | DRM atomic-state rename is outside this patch's audio helper hunks. |
| `0012` | backports | KEEP | 0 | 1 | 0 | — | Common TMDS-rate constant change is outside the no-mode audio return hunk. |
| `0013` | ceralive | KEEP | 0 | 1 | 0 | — | Applies unchanged. |
| `0014` | ceralive | KEEP | 0 | 1 | 0 | — | Applies unchanged. |
| `0015` | ceralive | KEEP | 0 | 1 | 0 | — | Applies unchanged. |
| `0016` | ceralive | KEEP | 0 | 1 | 0 | — | Applies unchanged. |
| `0017` | ceralive | KEEP | 0 | 1 | 0 | — | Applies unchanged. |
| `0018` | ceralive | KEEP | 0 | 1 | 0 | A18.1 | Code applies unchanged; its added note now cites v7.2's explicit no-unload statement. |
| `0019` | ceralive | KEEP | 0 | 1 | 0 | — | Applies unchanged. |
| `0020` | ceralive | KEEP | 0 | 1 | 0 | — | Applies unchanged. |
| `0021` | ceralive | KEEP | 0 | 1 | 0 | — | Applies unchanged. |
| `0022` | ceralive | KEEP | 0 | 1 | 0 | — | Applies unchanged. |
| `0026` | ceralive | KEEP | 0 | 1 | 0 | — | Applies unchanged. |
| `0027` | ceralive | KEEP | 0 | 1 | 0 | — | Applies unchanged. |

## Hunk-by-hunk ledger

### Context rules

#### R1 — `0001`, `rk3588-base.dtsi`, encoder-node insertion

The hunk adds the MPP service, CCU, and two encoder/MMU pairs between
`vdec1_mmu` and `av1d`. Its neighbouring power-domain anchor changed before the
previous base from `RK3588_PD_VDPU` to `RK3588_PD_RKVDEC1`. The five v7.2 DT
commits inspected for this bump reorder vdec registers and add RGA3, AV1 IOMMU,
CSI, and VICAP nodes; none changes an added encoder line or the
`vdec1_mmu`→`av1d` relationship. R1 replaces only that context line. All 15 hunks
then apply; the other 14 need no rule.

#### R2 — `0005`, `snps_hdmirx.c`, private-structure insertion

The six audio members remain immediately after `cec`; the mainline
`phy_rw_lock` remains between them and `stream_lock`. R2 inserts that one current
base line as context. The structure is private, unpacked, and accessed by member
name. All 18 hunks then apply; the other 17 need no rule.

### `0009` — v7.2 system-heap adaptation

`fd55edff8a0a` changed `DMABUF_HEAPS_SYSTEM` from bool to tristate and added module
metadata. `f7606400f19c` moved `system_cc_shared` under
`DMABUF_HEAPS_SYSTEM_CC_SHARED` and wrapped its paths in `cc_shared_buffer()`.
Those changes are real and require a first-party in-place revision. The intent is
unchanged: when enabled, a second heap named exactly `system-uncached` uses the
system allocator, non-cacheable mappings, one allocation-time clean, and skipped
CPU sync only for that heap.

| Hunk | File / area | Disposition and intent-preservation note |
|---:|---|---|
| 1 | `Kconfig` | **A9.1.** Re-anchor before `DMABUF_HEAPS_SYSTEM_CC_SHARED`; keep the new symbol bool and require `DMABUF_HEAPS_SYSTEM=y`, so the direct `arch_dma_prep_coherent()` call remains built-in and functional. |
| 2 | `system_heap.c` include | Keep: add `dma-map-ops.h`. |
| 3 | heap private data | Keep: add `uncached`. |
| 4 | exported-buffer data | Keep: add `uncached`. |
| 5 | attachment data | **A9.2.** Re-anchor before the new `cc_shared_buffer()` macro; still adds only the uncached flag. |
| 6 | attachment initialization | Keep: propagate the flag. |
| 7 | DMA map | **A9.3.** Preserve v7.2's `cc_shared_buffer(a)` expression, then OR `DMA_ATTR_SKIP_CPU_SYNC` only for uncached attachments. |
| 8 | DMA unmap | Keep: mirror the uncached map attribute. |
| 9 | begin CPU access | Keep: cached buffers still execute every sync. |
| 10 | end CPU access | Keep: cached buffers still execute every sync. |
| 11 | userspace mmap | **A9.4.** Preserve `cc_shared_buffer(buffer)` and independently apply `pgprot_writecombine()` only to uncached buffers. |
| 12 | kernel vmap | **A9.5.** Same independent treatment as mmap. |
| 13 | allocation local | Keep: read `priv->uncached`. |
| 14 | buffer initialization | Keep: store the flag. |
| 15 | allocation clean | **A9.6.** Re-anchor after v7.2's conditional CC-shared decryption; update the note to state why the `=y` dependency makes the unexported coherent-prep call valid. The clean itself is unchanged. |
| 16 | uncached private data | Keep: define the second heap's drvdata. |
| 17 | registration | **A9.7.** Register `system-uncached` after `system` and before v7.2's CC-shared early-return guard. This preserves both the new base's CC-shared policy and the userspace-visible uncached heap. |

### `0018` — truthful partial registration

All five mechanical hunks apply after the final `0009`: four registration/test
seam hunks in `system_heap.c`, then the new KUnit file. **A18.1** changes only the
added explanatory note and generated rationale: `fd55edff8a0a` explicitly says
the modular system heap cannot unload because the required infrastructure is
missing. Module loading changes when registration runs; it does not create a
rollback after the second `dma_heap_add()` fails. The tested partial-registration
semantics and all executable lines are unchanged.

### All other active members

Every hunk of the remaining active members applies as generated from the
pre-bump source: `0001` 15, `0002` 8, `0003` 2, `0005` 18, `0006` 5, `0008` 2,
`0010` 7, `0011` 3, `0012` 2, `0013` 18, `0014` 31, `0015` 11, `0016` 17,
`0017` 21, `0019` 7, `0020` 7, `0021` 36, `0022` 7, `0026` 5, and `0027` 5.
R1 and R2 are the only context rules. No `upstream/` or `backports/` byte changed.

## Patch-ID / content check against `v7.2`

Apply success was not treated as proof that a fix was still absent. The
sequential pre-probes reverse-failed for every active member, while content probes
confirmed the introduced driver directory, UAPI, DT labels, HDMI-RX symbols,
uncached heap, combphy erratum bit, dw-hdmi-qp helper behavior, and later
rkvenc/HDMI-RX hardening were not already present. `0007` was the sole opposite:
forward failed and reverse succeeded, matching its registry retirement because
`8d4346ecd495` is in the base.

The inspected drift inventory produced these independent results:

- `54eff31301a0`: real workqueue rename in existing HDMI-RX call sites. The only
  added `system_unbound_wq` reference is frozen `upstream/0002`; v7.2 still
  declares both `system_unbound_wq` and `system_dfl_wq`, and `0002` applies, so no
  `0028` fixup is justified.
- `0b31f297557f` + `be2b5b17b705`: real SSC refactoring/fix. `0010`'s RTERM
  register path remains separate and applies unchanged.
- `5164f7e7ff8e` + `fb145be7964d`: real DRM atomic-state and common TMDS-rate
  changes. Both frozen backports apply unchanged; no behavioural resolution is
  needed.
- `b481c11cd20`, `5052c99cf052`, `6ddfbec80077`, `25ee898961a2`, and
  `c7126247fb79`: real `rk3588-base.dtsi` churn, all outside the encoder payload;
  R1 is sufficient.
- `643d6733e58c` + `0c2c0b6cdd71`: real Orange Pi HDMI-output/pinctrl churn,
  outside `0006`'s HDMI-RX audio card and I2S enablement hunks.
- `fd55edff8a0a` + `f7606400f19c`: real modularization and CC-shared isolation;
  resolved by A9.1–A9.7 and A18.1.
- `hdmi-codec.c`: the prior “ZERO” claim was not literally true. Live path
  history found `9c61998c9c85`, a guard-based mutex refactor. No series member
  patches `sound/soc/codecs/hdmi-codec.c`, so it creates neither context nor
  payload drift.

## Stable overlap — `d1162a5adbb5`

Mainline `d1162a5adbb5` lengthens the HPD-low delay in
`hdmirx_hpd_ctrl()` from 100 ms to 150 ms. The GitHub comparison reports `v7.2`
21,100 commits ahead and zero behind that commit, with the commit itself as the
merge base. Against a clean `v7.2` tree its one-file diff gives:

```text
forward git apply --check: 1
reverse git apply --check: 0
git apply --3way --check: 0 (already applied cleanly)
```

`0002` does not rewrite that function. It adds call sites, IRQ exclusion around
EDID replacement, delayed hotplug work, lock-loop retries, DMA reset, and timing
constants. Its preimage forward-applies and reverse-fails in the prefix state.
The mechanisms still stack, and source alone still cannot answer whether `0002`
is redundant on hardware; the existing hardware-gated retirement question stays
open rather than being invented as a rebase resolution.

## Stopped for behavioural judgement

**None.** No frozen-lane payload drift was found. No new fixup ordinal and no
additional retirement were needed.

## Verification and compile evidence

`scripts/apply.sh` applies all 22 members to a clean checkout of the pinned v7.2
commit and passes every post-apply assertion. The machine-readable pre/post rc
record is in the v72-rebase disposition evidence.

Compile evidence: see the v72-rebase evidence bundle.

The patched tree also builds. A cross `aarch64-linux-gnu-` toolchain produced
`Image`, the module set and the device-tree blobs from arm64 `defconfig` merged
with the downstream CeraLive edge Kconfig fragment, at zero compiler errors; the
bundle carries the toolchain identity, the whole build log, the resolved
`.config` and the artifact digests. That resolve needed one added fragment line
for v7.2, because upstream introduced a new arm64 platform prompt that
`defconfig` also enables — the bundle's fragment verdict has the reasoning, and
applying it belongs to `image-building-pipeline`, not to this repository.

This ledger does not itself claim v7.2 board validation. A tree that compiles is
not a board that works, and board evidence recorded against v7.1.7 remains
historical.
