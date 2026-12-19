# Virtual collections and scrolling

The data source exposes count, stable key, content version, estimated extent, build-visible and optional range prefetch. App models own durable edits and selection by key. A recycled visual slot cannot inherit the previous item's hover, input composition or thumbnail completion.

## Range queries

Fixed rows of height h use floor(offset/h) through ceil((offset+viewport)/h) exclusive, clamped to count. Reject nonpositive h. For variable heights maintain a prefix-sum index with point updates and an inverse lookup. Use f64 cumulative coordinates, convert to f32 after subtracting viewport origin. A Fenwick tree suffices for mostly stable ordering. Measure insertion costs before introducing chunked trees.

Record the first visible key and its local pixel offset before applying height corrections. Restore that offset after corrections. If deleted, choose the next surviving neighbor then the preceding one. While pinned to the bottom of a chat, preserve end distance unless the user explicitly scrolls away.

## Recycling

Pool enough rows for viewport plus bounded directional overscan. A focused editor can keep one additional live slot. Cancel capture or composition through the normal protocol before eviction. An offscreen semantic item may be realized on demand by key. Prefetch prioritizes visible requests and cancels stale queue entries on reversal.

## Stress cases

Scroll a million 24-unit rows to the end and ensure unit deltas remain visible. Insert 40 items above the anchor while late image heights arrive. Reorder selected rows during drag. Reverse direction at high velocity with a small decode budget. Assert stable focus, bounded pool growth and no index reuse bugs. Benchmark viewport movement separately from decoding and from a collection-wide sort.

## Further design work

- [48 · Layout execution, adaptive composition and long lists](48-layout-engine.md)
- [52 · Performance lab · experiments that can reject a design](52-performance-lab.md)
