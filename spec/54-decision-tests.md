# Architecture choices with reversal criteria

> Historical design note. [The native implementation decision](56-native.md) supersedes SDL proposals and pre-implementation estimates.

A modern design should still be replaceable when evidence changes. Here are the experiments most likely to affect the public API or the time required to reach a usable desktop library.

## 1. Does the parent writer feel natural?

Implement the same counter, toolbar, conditional section, keyed list and custom chart as a parent writer, scoped begin/end builder and typed tuple. Hold the internal records constant. Measure handwritten application code, number of explicit type annotations, diagnostic length for a mismatched field, object size and incremental edit time. Ask whether a designer can rearrange children without changing the component's type or secretly changing state identity.

Prefer parent writers initially. Keep explicit begin/end only where streaming is essential. Offer tuples as optional sugar if the measured build cost stays reasonable. If a common view requires a heap allocation just to build an array of heterogeneous child types, the API needs another pass.

## 2. How fine should reactivity be?

Build a list whose row has status, name, progress, menu and selection. Update one progress value, 1% of names, the entire theme and the interval of visible items. Compare whole-scope rebuild, per-binding dependency tracking and a versioned range adapter. Include graph construction, changed-edge churn and removal. The expected winner varies. Small components should not need to manually subscribe to every scalar. Dense animated values should not rebuild entire rows.

Use phase-aware reads and explicit bindings in the first API. If a watch graph makes a large uniform palette update expensive, permit palette indirection or a single versioned block. A benchmark win that makes stale values possible is rejected.

## 3. Can motion survive long-running application work?

First move deliberate IO and expensive CPU tasks off the UI thread. Then inject a 50 ms synchronous handler and record the visible disruption. Compare a single thread, a pure worker that calculates the next poses, and an independently presenting prototype only on a host that supports ownership transfer. Measure click accuracy during the stall, queue depth, latest displayed version and shutdown latency. The state machine must remain deterministic.

The source-level boundary between model and presentation is justified even if the worker variant loses. A GPU that continues animating while hit testing the wrong item is not an improvement.

## 4. Should there be a production CPU renderer?

[CPUI's renderer](../.ref/cpui/crates/cpui-render/src/renderer.rs) and [Rune's architecture](../.ref/rune/ARCHITECTURE.md) make different tradeoffs around CPU work. For zer0 begin with a small CPU oracle for color, geometry and deterministic headless tests. Add a production path only after testing whether first useful content is materially delayed by driver launch or a supported environment cannot provide the required GPU.

If CPU boot is explored, keep text, layout and hit geometry identical. Capture the handoff frame and compare the first GPU picture to the last CPU one. Test gamma, glyph baseline and focus continuity. Publish startup numbers for both paths. A small binary that quietly omits difficult effects from the fallback must advertise that capability difference.

## 5. How much native integration is essential?

Create a document field, clipboard path, drag destination, modal, two windows and an accessible virtual list. Exercise them with real input tools on each supported OS. Compare the SDL-adapter path with the narrowest native replacement for any failed behavior. Keep the successful parts of the adapter. [Masonry's pass architecture](https://github.com/linebender/xilem/blob/main/masonry/ARCHITECTURE.md) provides a useful comparison for separating event, update, paint and accessibility passes at the root.

A limitation in text composition is not evidence that the GPU driver needs replacing. An inability to schedule a frame independently is not evidence that every widget should change. Attach each finding to one boundary and a minimal reproducer.

## 6. Is the advanced effect path portable?

Capture the [foil fixture](44-material-abi.md) on each backend with known constants. Compare channel ordering, premultiplication, derivatives and projective clipping. Test the [blur plan](45-render-plan.md) after a resize and while the region moves. Compare fallback visibility under high contrast and reduced transparency.

If WGSL translation demands a custom binding rewrite for every new effect, prefer a narrower source contract until tooling improves. If HLSL introduces backend-specific logic in ordinary applications, retain a source-neutral library of primitives and explicit material packs. An unsupported shader must produce an actionable build diagnostic or a declared runtime alternative.

## 7. What does Coffee actually establish?

A second search located the author's public descriptions and screenshot comparisons but did not establish a public source tree or a reproducible native harness. The [Coffee evidence ledger](31-coffee.md) remains a set of reported observations. Infer no allocator design, rendering strategy, API patterns or platform portability from those numbers alone.

The first useful comparison is internal. Hold the app, pixels, input trace and machine fixed. Remove an optimization and observe which counters change. Then compare against another framework with an independently reviewed equivalent application. Do not publish a ranking based on unrelated screenshots.

## Stopping rules

Stop investing in a variant when it violates a correctness invariant, cannot be tested on a required platform or differs only within benchmark noise while adding significant maintenance work. Record the failed attempt and keep the isolating test. Reopen when the platform, workload or tooling changes. This is how experimental work produces a smaller production surface.
