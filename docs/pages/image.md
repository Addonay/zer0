title: Image
summary: Pictures and SVG, from files, from memory, or from pixels.
---
```zig
ui.image(.{
    .src = .file("cover.jpg"),
    .alt = "A harbour at night",
    .fit = .cover,
    .style = s.wPx(240).hPx(160).rounded(.lg),
})
```

A source is one of these:

| Source | Is |
|---|---|
| `.file("cover.jpg")` | A file on disk, read when it is first shown. |
| `.embed(@embedFile("logo.svg"))` | A file compiled into the program. |
| `.bytes(data)` | A file in memory. It is copied. |
| `.{ .texture = id }` | Pixels given to `window.setTexture`. |

PNG, JPEG, WebP, GIF, BMP, QOI and SVG are decoded on another thread. An SVG is drawn for the size it has on the screen, so it stays sharp; `ui.svg` is the same function by another name.

`tint` keeps only the shape and fills it with a colour, for icons of one colour: `.tint = .primary`.

> Decoding needs a second thread, so there is no live preview here. `zig build run-images` in the repository has one.

`part` shows a part of a picture, in shares of it, which is how a sheet of small pictures is used.

## Pixels of your own

`window.setTexture(id, width, height, pixels)` takes four bytes for each pixel: red, green, blue and alpha. The id is a number of your choice. When only some of it is new, give only that:

```zig
try window.updateTexture(frame_id, .{
    .x = 0,
    .y = line * line_height,
    .width = width,
    .height = line_height,
    .pixels = new_line,
});
```

Only what changed goes to the GPU, once for each picture. An app whose pixels change more often than that makes them in [`onFrame`](windows#hooks).

{{options TexturePart}}

## Options

{{options PictureOptions}}
