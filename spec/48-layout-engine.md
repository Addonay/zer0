# Layout execution, adaptive composition and long lists

The layout engine has to serve both a conventional application and highly customized visual scenes. The first deliverable is a precisely documented subset. [Flexbox](https://www.w3.org/TR/css-flexbox-1/) and [Grid](https://www.w3.org/TR/css-grid-2/) are algorithm references. A convenient name such as row does not imply CSS conformance.

## Constraint vocabulary

```zig
const Available = union(enum) {
    definite: f32,
    min_content,
    max_content,
    unbounded,
};
const Axis = struct {
    available: Available,
    known: ?f32,
    parent_basis: ?f32,
    min: f32 = 0,
    max: ?f32 = null,
};
const Measure = struct {
    inline_axis: Axis,
    block_axis: Axis,
    query: enum { both, inline_only, block_only, baseline },
    direction: Direction,
};
```

A known dimension fixes the box subject to documented clamps. A finite available dimension constrains negotiation. A parent basis resolves percentages and might differ from available space after margins. Max-content measures unwrapped preferred content. An unbounded scroll axis can still contain explicit line breaks. Keep these distinctions through the cache key and diagnostics.

[Rune's layout key](../.ref/rune/crates/rune-layout/src/cache/key.rs) represents special values and masks axes. Its [cache pool](../.ref/rune/crates/rune-layout/src/cache/pool.rs) stores less common payloads outside the hot record. Start with an explicit tagged key and equality oracle. Introduce bit packing only after proving that zero, absent, intrinsic, unbounded and parent-basis changes cannot collide.

## How a workspace declares space

```zig
const shell = try v.grid(.workspace, .{
    .columns = &.{
        .{ .bounded = .{ .min = 180, .ideal = sidebar_width, .max = 420 } },
        .{ .px = 1 },
        .{ .fraction = 1 },
    },
    .rows = &.{ .content, .{ .fraction = 1 }, .content },
});
try shell.slot(.toolbar, .{ .column = 0, .span = 3, .row = 0 }, toolbar);
try shell.slot(.tree, .{ .column = 0, .row = 1 }, project_tree);
try shell.slot(.split, .{ .column = 1, .row = 1 }, divider);
try shell.slot(.editor, .{ .column = 2, .row = 1 }, editor);
try shell.slot(.status, .{ .column = 0, .span = 3, .row = 2 }, status);
```

For a 1200-unit window, ideal sidebar 300 and separator 1, editor width is 899. If the editor requires 480, the sidebar can shrink to its minimum before switching to a drawer. At 640 units the minimum 180+1+480 does not fit. Choose the compact presentation before the actual layout overflows. Do not have a child mutate the parent width inside its measure callback.

## Adaptive scopes

A container query evaluates on the constraints supplied by its parent, not the size produced by the branch it selects. This breaks the common loop where one branch makes itself small enough to switch back immediately. An example chooses an expanded panel at width 700 and stays expanded down to 680. A stateful threshold needs an explicit previous committed mode. A stateless breakpoint with a fixed threshold is preferable where possible.

When a navigation rail becomes a drawer, keep its selection in the workspace model. If a focused search field changes parents, use an explicit focus transfer and preserve query data. Do not implicitly migrate arbitrary local state across the tree. If composition cannot be migrated safely, keep the editor mounted and change placement.

## Measuring text-dependent rows

Measure icons, gaps and fixed actions first. Offer the remaining inline constraint to the title. If wrapping changes block size, bubble the result to row height and update the list index before placing the viewport. For baseline alignment report the first usable baseline from the actual rendered text, including fallback fonts. A missing baseline uses a declared edge policy. Clamping a height is not permission to drop the focus outline.

Use a work stack with enter, collect, distribute, remeasure and place phases. Revisit children only when their final constraints differ. A deep tree must not depend on native recursion depth. Expose per-node pass counts and constraint changes in the inspector. If repeated measurements encounter the same unresolved input, report the cycle and select a documented fallback rather than looping.

## Long lists as indexed geometry

```zig
const source = z.Rows(MessageId){
    .count = timeline.count(),
    .key_at = timeline.keyAt,
    .revision_at = timeline.revisionAt,
    .estimate = timeline.estimatedHeight,
    .build = MessageRow.view,
};
try v.virtualColumn(.history, source, .{
    .anchor = .preserve_first_visible,
    .follow_end = .{ .within = 24 },
    .overscan = .{ .base_viewports = 0.5, .max_viewports = 2 },
    .selection = timeline.selection,
});
```

A real adapter also carries stable context for these callbacks. The source supplies the same immutable revision for count, keys and range queries during one commit. A new ordering invalidates index-to-key maps even if every row's content revision is unchanged.

Represent the top of row i by exclusive prefix sum P(i). Its half-open interval is [P(i), P(i+1)). First visible is the first i with P(i+1)>offset. End exclusive is the first i with P(i)≥offset+height, capped at count. For an empty viewport return an empty interval. Remove collapsed rows from the visible index or explicitly support zero-length entries. The simple oracle rejects zero extents.

For heights [20,40,15,25], viewport [20,60) includes only the second row. [59,61) includes the second and third. Insert a 50-unit item before them and preserve the old anchor by changing offset 59 to 109. The same keys remain visible. These cases are executable in [the contract checks](checks/contracts.zig).

## Fill and overscan

[Rune's list fill state machine](../.ref/rune/crates/rune-runtime/src/runtime/virtual_list/fill.rs) bounds consecutive fill work and resumes using a tagged timer. That addresses a subtle performance failure when asynchronous heights continually change. Adopt the principle, measure the limit locally.

Prioritize a fully populated visible range. Then fill overscan with a separate time and count budget. Estimate directional lookahead as speed times measured row production latency, clamped to a small number of viewports. During fast direction reversal stop prefetching the previous direction. A placeholder must have stable geometry and a meaningful loading state. Avoid requesting full repaint because background overscan remains incomplete.

When row height is corrected, preserve the first stable visible anchor unless dragging a scrollbar thumb, following the end, or navigating to an explicit target. Thumb drag preserves normalized scroll fraction. End following preserves bottom distance. Explicit navigation prioritizes the target. Define this precedence in tests. Test selection anchors that survive sort and filters containing duplicate display labels.

## Scale gates

Benchmark initial creation, steady scrolling, mid-list insertion, resize, density change and font loading separately. Include 10,000 and 1,000,000 rows, then a small list whose entire content is visible. Record measured rows, cache hits by query, range index costs, visual slots, live gesture pins and outstanding async requests. A list that only performs well after visiting every row fails startup scalability.
