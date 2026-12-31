title: Drawing by hand
summary: A canvas and a paint list, for charts, editors and whatever has no widget.
---
`canvasWith` gives you a `PaintList` to fill with paths, text, pictures and rectangles. zer0 keeps what was painted, and asks again only when `revision` or the size changes.

{{demo canvas 300}}

Give it a `role` and a name, so that a screen reader has something to say about it.

{{options CanvasOptions}}

## Hearing the pointer

`on` after a node gives it handlers of its own. The points are in its own coordinates, and a press keeps sending moves until it is let go, also outside.

{{demo drawing 340}}

{{options NodeHandlers}}
{{options PointerInfo}}

## The paint list

{{methods custom_paint.zig:PaintList}}
