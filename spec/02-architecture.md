# Ownership and data flow

A retained tree stores identity and dependencies. A builder emits short-lived descriptions only for invalidated scopes. The renderer consumes a frozen scene plus property values, never a callback into arbitrary application code.

    application model → dependency tracking → keyed reconciliation
          ↑                                      ↓
    event routes ← presented hit index ← layout + semantic descriptions
                                                  ↓
                       motion samples → paint records + property trees
                                                  ↓
                             validated pass graph → device → surface

## Distinct lifetimes

| Owner | Owns | May borrow |
|---|---|---|
| Process runtime | host connection, worker queues, device, font registry | caller allocator until shutdown |
| Window | root, input routes, focus, scheduler, scene versions | process services |
| Mount | state slots, subscriptions, timers, task cancellation tokens | stable model handles |
| Commit | proposed edits, measurements, temporary keys | model snapshot for this turn |
| Submission | packed streams, GPU references, upload slices | immutable versioned resources until fence |

The same thread owns host callbacks, UI mutation and command encoding initially. Decode and file IO run on workers. Independent compositor updates mean independent invalidation, not necessarily a second thread. Split threads only if recorded UI stalls justify snapshot queues and the host permits presentation there.

## Package boundaries

Proposed root modules are core, ui, layout, text, motion, scene, render, host, semantics, widgets, diagnostics and testing. Core contains math, clocks, IDs and allocator utilities. Layout accepts a measurement interface and cannot import widgets. Scene accepts resolved glyph runs and paths, never strings requiring shaping. Render consumes scene, device and assets. Host knows opaque surface IDs, not application views. Widgets use public APIs. Tests inject time, surfaces, text metrics and events through the same seams.

A GPU reset destroys device-local objects only. Rebuilding a window cannot wipe shared application state. Removing one window cannot invalidate another window's font handles. Test by sharing an image across two surfaces, losing the device, closing one surface and drawing the other.

## Further design work

- [38 · Second design review · what should feel modern](38-design.md)
- [42 · A presenter that can explain every frame](42-present.md)
- [53 · Internal representation, cost model and the limits of cleverness](53-internals.md)
