<!-- Moved verbatim from AGENTS.md on 2026-10-05 by lean-rules-docs-landing-latam -->

## ROLE IN THE GROUP

Holds the **mainline-track RK3588 kernel patch series** for CeraLive: the
`rk3588-media-island` release series, HDMI-RX fixes, a `system-uncached` dma-heap,
ten **unmerged lore postings**, merged FUSB302 and I2S backports,
board Type-C policy patches and an experimental USB camera configuration delay,
assembled as one `git am` mailbox series pinned to an exact kernel tag.

The base is **`v7.2`**. **69 members are active across
89 slots**. `0004` was never published, and nineteen retired ordinals stay
burned. Evidence from `v7.1.7` is historical. See the README for the
Type-C port 0 qualification limits.

Produces **patch text only** — no `.deb`, no kernel, no image artifact. It is
therefore **NOT in the device image `REPOS` array** and has **no `versions.yaml`
pin**, for the same reason `ceralive-infra` has none: there is nothing for the
image pipeline to fetch.

Relates to:
- `image-building-pipeline/` — the production downstream consumer. Its immutable
  `patches_commit` selects this series for the shipped mainline 7.2 kernel.
- `rk3588-media-island/` — the source repository that publishes the nine mailbox
  members consumed byte-preserved through `island/`.

Upstream: GitHub fork of
[`rcawston/rockchip-rk3588-mainline-patches`](https://github.com/rcawston/rockchip-rk3588-mainline-patches),
imported at `e13a311` (2026-07-01).

