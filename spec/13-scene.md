# Paint records and compositing

A paint record is an immutable local stream of rectangles, borders, shadows, glyph runs, images, vector fills, strokes and material draws. Each references transform, clip and effect indices. Local bounds describe geometry. Ink bounds conservatively include antialiasing, stroke, outsets and filter support. Unknown ink bounds disable fine damage for the affected context.

## Stacking

A context emits background, border, in-flow children, ordered positioned children and overlays. Stable insertion order resolves equal z. A portal explicitly targets another context while keeping its logical focus owner. A group with overlapping children and 50% opacity must composite as a unit. Applying half opacity per child gives the wrong overlap color.

Batch adjacent compatible draws by pipeline, target, texture bindings, blend and clip. Reorder only under an explicit nonoverlap proof. A backdrop read ends a batch. Start with strict painter order and a counter for batch breaks. Avoid invisible GPU work by early scissor rejection.

## Property trees

Transforms store parent, local matrix, world value, inverse validity and revision. Clip nodes refer to the transform in which the shape was defined. Effect nodes describe isolated opacity, mask, blend and filter operations. A moving parent updates world values lazily. Picking uses the same sampled revisions. A singular transform is invisible for picking.

Promote to a raster cache only after observing reuse and bounded physical size. Store the scale range at which cached text remains acceptable. Repaint at rest after zoom. Never cache a backdrop result without its input version. Compare against uncached rendering on overlapping translucent text, nested clips and zooming cards.

## Further design work

- [45 · Compiling a card wall into GPU work](45-render-plan.md)
- [42 · A presenter that can explain every frame](42-present.md)
