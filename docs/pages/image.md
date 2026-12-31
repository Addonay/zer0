title: Image
summary: Pictures from files, from memory, or from pixels.
---
```zig
try v.image(.cover, .{ .path = "cover.jpg" }, .{
    .width = .{ .px = 240 },
    .height = .{ .px = 160 },
    .fit = .cover,
    .corner_radius = 12,
    .accessible_name = "The cover",
});
```

A source is `.{ .path = "…" }`, `.{ .bytes = @embedFile("…") }`, or `.{ .texture = id }` for pixels that were given to `Ui.setTexture`. PNG, JPEG, WebP, GIF, BMP, QOI and SVG are decoded on another thread; SVG is drawn for the size it has on the screen, so it stays sharp. `.mask = true` keeps only the shape and fills it with `tint` or the text colour, for icons of one colour. The placeholder shows until it is done.

> Decoding needs a second thread, so there is no live preview here. `zig build run-images` in the repository has one.

## Options

{{options view.zig:ImageOptions}}
