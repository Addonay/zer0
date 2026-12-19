# Verification and release gates

Use a fake clock and deterministic input source by default. Headless layout tests use fixed font metrics. Real text tests pin font files and shaping versions. Device tests log actual driver, output encoding, DPI and backend. A skipped device test is a coverage gap.

## Verification layers

| Layer | Cases | Evidence |
|---|---|---|
| Pure math | spring branches, transforms, color, clipping | high-precision examples, randomized invariants |
| Runtime | stale handles, event ordering, cancellation | model trace, leak and failure injection |
| Layout | intrinsic size, percentages, baseline, RTL | canonical box tree and differential fixtures |
| Renderer | clips, alpha, masks, filters, glyphs | reference patches, backend captures and diffs |
| Host | scale, input, sleep, window destruction | native traces on each OS |
| Experience | five flagship apps | recordings, keyboard and screen-reader walkthroughs |
| Performance | cold, warm, churn and pressure | raw samples, provenance and regressions |

## Golden policy

Maintain exact structure tests alongside tolerant image tests. Compare in a declared color space. Start with exact matching for synthetic opaque rectangles. For antialiased edges publish error distributions and exception masks scoped to known rasterization differences. Never mask the whole text layer. Capture failures at native scale. Require review for updated goldens and preserve before/after pairs.

## Fault suite

Force OOM at each allocation index during creation and commit. Randomize close, input and async result order. Lose the device mid-transition. Change locale while a measurement result is pending. Trigger hard image pressure with all upload slots occupied. Run repeated open/close cycles and verify the live resource count returns to a documented steady baseline.

## Release decision

A green Linux build alone is a Linux milestone. A desktop alpha requires a real interactive run on each OS, documented unsupported features, a clean example build outside the checkout and reproducible replay data. Any wrong text insertion, broken keyboard escape, use-after-free or lost-input issue blocks promotion. Record cosmetic differences with owners and reproductions.

## Further design work

- [55 · A review path and the first implementation boundary](55-review.md)
