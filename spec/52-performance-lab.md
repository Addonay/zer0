# Performance lab · experiments that can reject a design

A library can have a beautiful idle screenshot and a terrible interaction path. It can also post low CPU numbers by submitting incomplete content. Compare correctness first, then cost. This document turns the initial targets into a procedure that can produce negative results.

## Reproducibility package

Every published run contains application revision, dependency lock information, build command, compiler version, target CPU, optimization, debug information policy, shader artifacts, machine description, driver, monitor settings, power policy, ambient workload notes, asset hashes, input trace, camera or system timing method, raw samples, summary script and the exact screen being compared. A benchmark must state whether the same behavior was reproduced by a native implementation or approximated by a synthetic scene.

```json
{
  "schema": 1,
  "case": "shelf.warm.reverse",
  "seed": 1729,
  "items": 7300,
  "viewport_logical": [1440, 900],
  "scale": 2,
  "refresh_hz": 120,
  "image_px": [256, 256],
  "asset_mode": "resident_working_set",
  "overscan_viewports": 0.5,
  "warmup_frames": 240,
  "measured_frames": 10000,
  "trace": "reverse-v1",
  "blocking_readback": false
}
```

This is a proposed manifest, not a measurement. The harness must reject missing environment data for a published run. Raw timings should be recorded as integer nanoseconds. Include timebase calibration if combining unrelated clocks.

## Explicit workloads

### Minimal launch

Create one window with a heading, editable field and enabled button. Beginning at process launch record first draw submitted, first displayed content, first successful input response and first GPU-rendered frame. If the application can paint on CPU first, label the transition. A blank background cannot satisfy useful content. Cold startup includes pipeline creation and discovery. A second series uses populated caches. Never label the second series cold.

### Gallery

Create a 7,300-item stable manifest. Use colored identification patterns that make accidental slot reuse visible. Keep the same aspect ratios and crop policy across implementations. Do three runs.

1. Resident working set. Upload the tested range before measurement. Scroll and reverse within the range. This measures geometry, patching, sampling and submission.
2. Cold traversal. Begin from compressed files. Include reads, decode, queueing, upload, eviction, placeholder duration and visual completion. Record thumbnails still missing at each deadline.
3. Pressure. Lower budgets below the normal overscan requirement. Verify the fallback preserves visible items and avoids an unbounded decode loop.

Define a scroll trace in logical pixels versus time, not frame number. For example ramp to 1,800 units/s over 0.25 s, hold for 2 s, reverse over 0.5 s, return and pause. Integration of this trace must be deterministic across refresh rates. For a warm allocator test repeatedly traverse a bounded segment after priming. For input latency use actual input instrumentation as a second experiment.

### Document edit

Use 10,000 lines of fixed seeded content with ASCII, RTL text, combining characters, tabs and a few extremely long lines. Insert at the beginning, middle and end of a paragraph. Include deletion that joins paragraphs and an IME commit. Record changed source bytes, paragraph shapes, line breaks, visible glyph uploads, caret correction and the displayed revision. Separate document data-structure cost from layout and rendering.

### Dense grid and resize

Specify 13,000 logical items and report how many are actually visible. Run a fully visible tiny-cell variant separately from virtualization. Sweep width through column thresholds at a fixed rate, then oscillate around one threshold. Count live and retained hidden cells, measure passes, duplicate builds, texture allocations and visual gaps. Record final layout correctness after the resize stops.

### Pure motion

Use 200 cards with independently sampled transforms and one moving overlay. Compare static group transforms, unique springs, live text layout and isolated filters in separate cases. Verify a transform-only run has no structural evaluations after warmup. Then deliberately animate layout to quantify the trade. An interpolated picture with no current hit map fails the interactive variant.

## How to count allocations honestly

Track at least four boundaries. First, requests by UI data structures including arena allocations. Second, operations reaching backing allocators. Third, native library allocation activity where observable. Fourth, GPU object creation and memory reservations. Count calls, bytes requested, live bytes, retained capacity, peak, resizes and remaps. Record failed attempts. A rewind is not a deallocation of backing pages.

```text
scope=scroll.core
  arena_requests               observed separately
  allocator_alloc_resize_remap must equal zero for warm gate
  transient_bytes_written      bounded, compare with prior revision
  retained_capacity_delta      must settle after priming
  native_heap                  measured or explicitly unavailable
  gpu_resource_creations       zero in fixed resident case
```

A very large arena can win one counter by losing the memory budget. Measure capacity after a resize spike, a return to the original size and a period under memory pressure. A library promising predictable behavior must explain the retained peak.

## Timing and statistics

Collect one row per attempted frame. Include dropped, deferred and superseded frames. For a sorted series of N samples use nearest-rank percentile at index ceil(pN)−1. Report each round independently and summarize round medians. Do not pool variable-duration runs without reporting the weighting. For noisy data show the distribution and repeat with interleaved ordering. Do not claim a speedup when the difference falls inside ordinary run-to-run variation.

Measure event-to-dispatch, dispatch-to-model, model-to-submit, queue, GPU and display timestamps where available. GPU completion is not display confirmation. For events coalesced into a frame, publish latency from the oldest and newest included samples. The slowest one percent needs an associated cause breakdown, not just a percentile.

## What would change the architecture?

| Observation | Experiment | Decision |
|---|---|---|
| Graph maintenance dominates dense lists | compare individual signals with one versioned visible-range source | expose range subscriptions if cheaper |
| Submission dominates even when pixels are unchanged | compare scene reuse with full recording | add presentation-only path before threads |
| Drivers stall during first interaction | precreate only required pipeline variants | adopt bounded prewarming if startup remains acceptable |
| Per-view monomorphization dominates rebuilds | compare generic wrappers with concrete descriptors | erase earlier at the recording boundary |
| Rare frames spend most time dropping retained objects | split reclamation into bounded batches | keep correctness releases lossless |
| Native OS input latency exceeds synthetic results | trace event waiting, wake and submit separately | fix pacing before optimizing layout |

[Rune's retained hot-loop regression suite](../.ref/rune/crates/rune-present/src/hot_loop_tests.rs) suggests precise tests for reusing base streams, scanning glyph pages and avoiding copies. Use the same discipline when accepting optimizations. A source inspection can suggest a test but cannot establish the result for zer0.
