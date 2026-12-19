# Compiling a card wall into GPU work

This is a worked pass plan, memory budget and correctness oracle. It tests more than whether a shader compiles.

## Scene

Take a 1440 × 900 logical window at 2×. A background gradient fills it. Three overlapping 300 × 420 cards use four illustrated planes each. The front card is tilted and receives a foil overlay. A 360 × 120 translucent panel reads the underlying scene, blurs it with sigma 8 logical pixels and draws a crisp title. An independent keyboard focus ring must stay sharp.

The physical frame is 2880 × 1800. At four bytes per pixel one color image costs 20,736,000 bytes before padding. At eight it costs 41,472,000. Duplicating full-frame floating-point targets for every effect can dominate the memory cost of the entire application.

## First correct pass plan

| Pass | Reads | Writes | Lifetime |
|---|---|---|---|
| P0 | sampled illustrations, gradient | working color A | retain until output |
| P1 | four foreground planes and masks | isolated card B | through P2 |
| P2 | B and foil parameters | A with attachment load | B dead afterward |
| P3 | expanded subregion of A | half-resolution C | through P4 |
| P4 | C | horizontal result D | C dead afterward |
| P5 | D | vertical result E | D dead afterward |
| P6 | E, tint, foreground glyph atlas | A with attachment load | E dead afterward |
| P7 | A | encoded swapchain image | finish submission |

P2 and P6 may use attachment blending without sampling A as a bound texture. The backdrop is copied before P6. If a blend mode requires sampling the existing destination, insert a distinct copy or version. Do not silently introduce an attachment feedback loop. Ordinary isolated opacity should not require a new full-frame image.

## Bounds and aliasing

A padded panel footprint before clipping is 816 × 336 at 2×, since 3σ expands by 48 physical pixels per side. The half-size images are 408 × 168. At eight bytes per texel each needs 548,352 bytes. C and E do not overlap, so two temporary textures can serve the three blur stages if compatible. The lower-bound intermediate pair costs 1,096,704 bytes. Account separately for alignment, filter halos, transfer resources and driver allocations.

The isolated card at 600 × 840 needs 4,032,000 bytes at eight bytes per texel before additional bleed. If perspective is applied during P2, keep B in local plane space with enough resolution for maximum projected magnification. If perspective is baked into B, compute projected extents and clip against the near plane. Use the same convention for hit geometry.

## Compiler outline

1. Expand paint contexts into logical operations in painter order. Record shader access domains and conservative screen footprints.
2. Introduce isolation only for operations requiring grouped opacity, local filtering, destination-dependent blending or explicit cache capture.
3. Create resource versions, mark exported history, readback and present nodes as roots. Cull unreachable nodes, including unused debug captures.
4. Validate that every read has a producer with matching format and initialized extent. Reject zero dimensions, overflow, negative margins and undeclared dependencies.
5. Order passes by dependency and explicit painter constraints. Determine lifetime intervals. Assign compatible physical resources by nonoverlap. Start with no memory aliasing inside a logical pass.
6. Lower transitions to backend actions. Record target switches, load/store, resolves and descriptor changes. Emit a graph dump with physical allocation IDs.
7. Compare the result against a reference plan with no reuse, fusion or partial redraw. A failed optimization can be disabled independently.

## Tile damage example

If the card moves behind the panel, its previous and new ink bounds both contribute. Intersect their union with the expanded panel input, not merely the visible rectangle. Movement 10 pixels outside the border can still change the blur. If a backdrop portion is unchanged and the card merely changes a uniform outside the sample area, retain the panel result. A history shader invalidates itself according to its own wake policy.

A nonpreserved swapchain cannot be patched using old pixels assumed to exist. Either maintain a valid intermediate backing store or redraw the full output. Even when only a small region is recomputed, the final copy can be full-screen. Report pixels recomputed and pixels presented separately.

## Visual oracle

Use [source-over compositing](https://www.w3.org/TR/compositing-1/) in a declared working space. Two opaque red children overlap in a group with 0.5 opacity over black. The overlap must be 0.5 linear red like the non-overlap. A result of 0.75 reveals that opacity was applied per child. Compare before encoding to avoid mistaking an sRGB code value for linear intensity. [CSS Color 4](https://www.w3.org/TR/css-color-4/) is a useful reference for explicitly distinguishing interpolation spaces.

Place a one-pixel moving white stripe behind the blur. Sample the profile on crossing each clip edge. Verify symmetry away from edges, bounded sampling and no seams at tile boundaries. Run the same scene with forced resource reuse disabled and with frames in flight. Only the latter may expose premature reuse.

## When advanced rendering pays off

Benchmark the same path-heavy illustration using cached CPU tessellation, coverage masks and a compute prototype. Separate static path reuse from animated path topology. Measure bandwidth, upload volume, overdraw and shader creation as well as CPU time. Do not add an indirect draw or compute dispatch solely for architectural fashion. Adopt it when representative workloads improve without sacrificing driver coverage or text clarity.
