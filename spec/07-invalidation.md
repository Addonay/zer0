# Change propagation and reuse

A mutation carries the narrowest conservative dirty mask. Property declarations own the classification. Application code may request wider invalidation when an external object changes.

| Change | Required work | Work that should be skipped |
|---|---|---|
| Row label changes | shape, measure, paint, semantics | unrelated rows |
| Foreground color | paint or instance patch | shaping, layout |
| Parent translation | transform, damage, picking, semantic bounds | child builders and measurement |
| Opacity crossing zero | composition, visibility policy | shaping |
| Font registry version | affected fallback runs and their ancestors | image decode |
| Scroll offset | viewport, virtual range, transforms, semantics | measuring existing fixed rows |
| Blur radius | pass bounds, dependency expansion, composite | layout unless explicitly reserved |

## Rules

Measure invalidation travels up until the parent's size and child-placement dependencies are unchanged. Constraint changes travel down only to affected descendants. Paint records live in local coordinates. A cached subtree stores resource versions and the inherited style fields actually read. Include scale where rasterization depends on pixels.

Union the old and new device-space ink bounds including shadows. A backdrop filter depends on content behind it, so intersect damage with its expanded sample rectangle and dirty the filtered output. Use a full redraw for unknown bounds, nonpreserved swapchains or excessive fragmentation until a measured tile strategy exists.

## Differential oracle

Replay the same event stream twice with fixed time. One run forces full rebuilding, layout and paint. Compare final boxes, order, picks, semantic snapshots and images to incremental output after every event. Include removing an overlapping child, swapping themes in a cached card, and moving content behind stationary glass. Inject a stale version deliberately to establish the test detects it.

## Further design work

- [40 · Incremental computation from first read to disposal](40-reactivity.md)
- [45 · Compiling a card wall into GPU work](45-render-plan.md)
