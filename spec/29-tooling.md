# Build graph, iteration and inspection

Proposed commands describe the eventual distribution. This review contains no build system.

| Command | Intended output |
|---|---|
| zig build check | semantic check of public modules and examples |
| zig build test | deterministic unit and headless integration suite |
| zig build gallery | interactive showcase using the default host |
| zig build replay | trace to snapshots, counters and image deltas |
| zig build bench | machine-readable measurements with provenance |
| zig build shaders | validate and regenerate target shader artifacts |

## Build boundaries

Keep native shims, font libraries and shader compilation independent of edits to application views. Cache artifacts by target, optimization, compiler identity, feature set and source hashes. Use a generated manifest for built-in shader binaries. A source checkout must support a documented offline build once pinned artifacts have been fetched. Keep .ref out of the build graph and package.

Avoid monomorphizing an entire UI tree. Prefer small typed front ends feeding concrete runtime functions. Measure a one-label edit, a layout algorithm edit and a shader edit separately. Track analyzed code, object size, link time and final stripped output.

## Reload ladder

First support theme, shader and image reload with validation and last-good rollback. Next implement restart with an opt-in versioned state snapshot. Exclude credentials, pointers, GPU handles and transient tasks. Native code hot replacement is experimental and needs a stable ABI, callback quiescence and unload tests. State restoration must be reported separately from true live code replacement.

## Inspector

Select an element to see its logical and physical bounds, inherited tokens, rebuild reason, measurement constraints, draw order, effective clips, semantic role and live tracks. Allow pausing time and stepping one presentation. Capture instrumentation cost by comparing tracing off and on.

## Further design work

- [39 · Authoring real components in Zig](39-authoring.md)
- [52 · Performance lab · experiments that can reject a design](52-performance-lab.md)
