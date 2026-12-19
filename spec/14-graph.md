# Render graph and GPU resource lifetime

A frame declares passes with typed reads, writes, attachment load/store policy, sample count, format, physical extent and color space. Each write creates a resource version. Reject reads of uninitialized regions, dependency cycles and same-subresource sampling while attached for writing. A previous-frame feedback edge uses a separate history texture.

## Compile

Walk backward from present and explicit readbacks, discard unreachable work, topologically order dependencies while preserving painter boundaries, calculate first and last uses, then allocate compatible transient images. Reuse storage only for disjoint lifetimes with backend-supported synchronization. Begin with whole-texture reuse. Record resource bytes and peak concurrent usage.

## Example — frosted dialog

1. Render underlying content to color A. Copy the visible dialog footprint expanded by filter support.
2. Downsample into B in linear space. Filter horizontally to C and vertically to D.
3. Composite masked D, tint and edge into A. Draw sharp dialog text afterward.
4. Convert to the surface encoding and present. Readback for tests taps a known encoding before presentation.

A second dialog above the first samples the already composited result. Reusing the first blur is legal only for matching source version, region, radius and scale.

## Device protocol

Acquire returns ready, temporarily unavailable, resize required, lost or fatal. Tie every upload and deferred destruction to a completion serial. Before acquiring a swapchain texture an SDL recording may be cancelled. After acquisition never cancel it. Follow the [lease protocol](43-device.md) and prepare a safe submission path before acquiring. On loss increment device epoch, discard stale handles, recreate pipelines and reupload visible assets first. Never use an old fence on a new device.

Test a failed acquisition after encoding preparation, rapid resize with two outstanding frames, abort halfway through a filter chain, memory pressure and device loss during atlas eviction.

## Further design work

- [43 · Device bring-up, frame leases and backend selection](43-device.md)
- [45 · Compiling a card wall into GPU work](45-render-plan.md)
