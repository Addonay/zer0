# Wuffs for Zig

Use Zig 0.17.1. The library depends only on the Zig standard library. zer0's
root build exports the module as `wuffs`. Inside zer0, use `@import("wuffs")`.
Applications that already import zer0 can use `@import("zer0").wuffs`.

```zig
const wuffs = @import("wuffs");

var image = try wuffs.Image.decode(allocator, bytes, .rgba8);
defer image.deinit();

const first_row = image.row(0);
```

`wuffs.decode` is the same function. The decoder identifies the encoded file
from the bytes. `image.source` describes that file, for example `.png`.
`image.format` describes the output pixels, for example `.rgba8`. Rows are
tightly packed, and `image.stride` is measured in bytes.

## Picking an entry point

| Task | Call |
| --- | --- |
| Identify a signature | `wuffs.detect(bytes)` |
| Inspect dimensions without decoding pixels | `try wuffs.Image.info(allocator, bytes)` |
| Read the first frame from an `*std.Io.Reader` | `try wuffs.Image.read(allocator, reader, .rgba8)` |
| Decode into existing storage | `try wuffs.Image.decodeInto(allocator, bytes, .rgba8, buffer)` |
| Decompress a recognized stream | `try wuffs.decompress(allocator, bytes, .auto)` |
| Decode raw DEFLATE | `try wuffs.decompress(allocator, bytes, .deflate)` |
| Validate a single JSON or CBOR value | `try wuffs.Json.validate(allocator, bytes)` or `try wuffs.Cbor.validate(allocator, bytes)` |
| Hash a slice | `wuffs.crc32.hash(bytes)` or `wuffs.sha256.hash(bytes)` |

Use `wuffs.detect(bytes).kind()` to distinguish supported image signatures
from compressed streams. A signature is only a hint. Use explicit entry
points for data without reliable headers, including JSON, CBOR and raw DEFLATE.
Free the slice returned by `decompress` with `allocator.free`.

## Images and ownership

`Image.decode` and `Image.read` return owned pixels. Call `deinit()` exactly
once. Reading uses a 32 KiB input window and may read ahead. For a framed
protocol, limit the reader to the encoded image. The decoder supports BMP,
ETC2, GIF, Handsum, JPEG, Netpbm, NIE, PNG, QOI, TGA, ThumbHash, WBMP and
WebP. Raw VP8 is available through `wuffs.raw.vp8.Decoder`.

The common pixel formats are `.rgba8`, `.bgra8`, `.rgba8_premultiplied`,
`.bgra8_premultiplied`, `.rgb8`, `.bgr8`, `.gray8` and `.bgr565`. A codec
can reject a conversion with `error.UnsupportedPixelFormat`.

For repeated decodes, allocate a destination once and reuse it. The returned
view borrows the buffer. Its contents may change on the next decode, including
on failure. Input and output must be disjoint.

```zig
const header = try wuffs.Image.info(allocator, bytes);
const buffer = try allocator.alloc(u8, try header.byteLen(.rgba8));
defer allocator.free(buffer);

const view = try wuffs.Image.decodeInto(allocator, bytes, .rgba8, buffer);
```

Use options to set limits, a background color, metadata callbacks, an explicit
source format, or partial recovery. The default is to fail on truncated data.

```zig
var image = try wuffs.Image.decodeWithOptions(allocator, bytes, .{
    .format = .bgra8_premultiplied,
    .max_dimension = 8192,
    .max_pixel_bytes = 64 * 1024 * 1024,
    .max_work_bytes = 32 * 1024 * 1024,
    .allow_partial = true,
});
defer image.deinit();
if (image.warning) |status| std.log.warn("{s}", .{status.message()});
```

These limits cover the specified buffers individually. Use a bounded allocator
for a total memory budget. Compression has separate output and work limits
through `wuffs.Compression.decompressWithOptions`.

For animations, keep the source bytes alive while iterating. The decoder
reuses a canvas, applies disposal between frames, and returns a borrowed view
valid until the next call to `nextFrame` or `deinit`.

```zig
var frames = try wuffs.Image.frames(allocator, bytes, .rgba8);
defer frames.deinit();
while (try frames.nextFrame()) |frame| {
    try display(frame.image.pixels, frame.duration_ms);
}
```

## Structured data

`Json.decode` and `Cbor.decode` take a visitor and return a consumed byte
count. The visitor's `pub fn onEvent` receives a tagged union. Copy text or
byte strings if they must outlive the call. JSON Pointer selects a subtree
without constructing a document tree.

```zig
const Visitor = struct {
    pub fn onEvent(_: *@This(), event: wuffs.Event) !void {
        switch (event) {
            .text => |value| std.debug.print("{s}\n", .{value}),
            else => {},
        }
    }
};
var visitor: Visitor = .{};
_ = try wuffs.Json.select(allocator, bytes, "/users/0/name", &visitor);
```

## Using the library outside zer0

If zer0 is already a package dependency, use its named module in your build.

```zig
const dep = b.dependency("zer0", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("wuffs", dep.module("wuffs"));
```

To use only this directory, copy it to `vendor/wuffs` or point the following
path at your checkout. No separate build script is needed.

```zig
const wuffs = b.createModule(.{
    .root_source_file = b.path("vendor/wuffs/root.zig"),
    .target = target,
    .optimize = optimize,
});
exe.root_module.addImport("wuffs", wuffs);
```

Run `zig build test-images` from zer0, or `zig test src/images/root.zig`
directly. The original low-level types, codecs, and streaming interfaces
are under `wuffs.raw`. The previous one-shot functions remain in `wuffs.aux`.

## Source

Adapted from Wuffs 0.4.0-alpha.13+4116.20261212, Copyright 2017 The Wuffs
Authors. The original distribution offers Apache-2.0 or MIT. See
[LICENSE-MIT](LICENSE-MIT). This implementation uses portable Zig algorithms
and exposes Zig types for the higher-level operations.
