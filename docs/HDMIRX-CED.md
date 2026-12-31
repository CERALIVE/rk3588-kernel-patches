# Locked HDMI channel errors (board qualification pending)

On Orange Pi, two 122-second captures produced four live source changes.
Every one followed channel 2 CED status `0x400000`, without a TMDS
transition or 5 V edge. The old AVP handler stopped DMA on every CED
threshold interrupt. The delayed worker reset the PHY and reported a
resolution change on relock. This explains the event, not the physical
cause of the channel errors.

0088 counts IRQ indications (not bit errors). With all three locks set,
an isolated indication latches a damage flag. The DMA thread consumes
it at idle using atomic exchange. The normal queue logic then reports
an affected buffer as errored, or discards an already-filtered startup
frame. Multiple indications before idle can describe one damaged frame.
Loss of any lock or eight indications in a one-second window takes the
existing full recovery path. Eight is a diagnostic policy threshold,
not a measured hardware limit. Clock changes and unplug are unchanged.

## Operator procedure

Use the approved three-module diagnostic boot and rollback procedure.
Verify running image, slot, module files and loaded note digests before
testing. No hot replacement. Record baseline and candidate separately.

1. Capture steady 1920x1080p60, distinct stereo noise at 48 kHz. Observe
   buffer sequence, error flags, frame progress, receiver debug level 2,
   V4L2 source events and the active engine source through Stop.
2. If an approved driver register test interface is available and the
   receiver is powered and locked, assert only channel 2 (`BIT(22)`) in
   `AVPUNIT_0_INT_FORCE` (offset `0x504c`) once. Never write a mask or
   status register to simulate it. Require a real handler count increment
   and `avp0_st:0x400000`; if force is unsupported or no safe interface
   exists, report injection untested. Do not substitute arbitrary MMIO.
   Expect an errored buffer, continued DMA and no reset or source event.
3. Repeat the original **two** 122-second ALSA recordings with the same
   mute/return switches, engine, source and observer window. Require
   continuing video and no standby, renegotiation, rejoin or source event
   after an isolated locked CED. Report natural IRQ count: zero natural
   hits is a clean recording, not confirmation of the IRQ path.
4. Separately change the actual mode and unplug/replug. Require normal
   change notification, queue failure on unplug and capture after return.
   If authorized, exercise the eight-in-one-second threshold separately;
   a reset is expected on that trial, not a failure of the isolated test.
5. Retain failures and restore stock modules, loaded notes, debug level,
   capture state, display and board lock; verify the normal stock boot.
