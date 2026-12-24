//! Decode a sequence using a reusable canvas and codec work buffer.
const std = @import("std");
const Image = @import("Image.zig");
const base = @import("base.zig");
const engine = @import("decode.zig");
const Input = @import("input.zig");
const Frames = @This();
const Allocator = std.mem.Allocator;
const Error = Image.Error;

allocator: Allocator,
input: Input,
session: engine.Session,
canvas: Image.View,
buffer: base.PixelBuffer,
work: []u8 = &.{},
backup: []u8 = &.{},
previous: base.FrameConfig = .{},
finished: bool = false,

pub const Frame = struct {
    /// Borrowed until the next call to nextFrame or deinit.
    image: Image.View,
    index: u64,
    duration_ms: u64,
};

pub fn init(allocator: Allocator, data: []const u8, format: Image.Format) Error!Frames {
    var input = Input.memory(data);
    var session = try engine.open(allocator, &input, .{});
    errdefer session.deinit(allocator);
    var config = session.config.pixcfg;
    const width = config.width();
    const height = config.height();
    config.set(@backingInt(format), base.PixelSubsampling.NONE, width, height);
    const size = std.math.cast(usize, config.pixbufLen()) orelse return error.MaxSizeExceeded;
    if (size == 0) return error.UnsupportedPixelFormat;
    const pixels = try allocator.alloc(u8, size);
    errdefer allocator.free(pixels);
    @memset(pixels, 0);
    var buffer: base.PixelBuffer = .{};
    if (!buffer.setFromSlice(&config, pixels).isOk()) return error.UnsupportedPixelFormat;
    return .{
        .allocator = allocator,
        .input = input,
        .session = session,
        .buffer = buffer,
        .canvas = .{
            .source = @fromBackingInt(@intCast(session.fourcc)),
            .width = width,
            .height = height,
            .format = format,
            .stride = width * format.bytesPerPixel(),
            .pixels = pixels,
            .warning = null,
        },
    };
}

pub fn deinit(self: *Frames) void {
    self.session.deinit(self.allocator);
    self.allocator.free(self.canvas.pixels);
    self.allocator.free(self.work);
    self.allocator.free(self.backup);
    self.* = undefined;
}

/// Restore only the rectangle touched by the previous frame. Keep the
/// snapshot allocation for later frames that request restore-previous.
fn snapshot(self: *Frames, rect: base.RectIEU32, save: bool) Error!void {
    const bpp = self.canvas.format.bytesPerPixel();
    const bytes = rect.width() * bpp;
    const needed = bytes * rect.height();
    if (needed > self.backup.len) {
        std.debug.assert(save);
        self.backup = try self.allocator.realloc(self.backup, needed);
    }
    for (rect.min_incl_y..rect.max_excl_y, 0..) |y, i| {
        const row = self.canvas.row(y)[rect.min_incl_x * bpp ..][0..bytes];
        const saved = self.backup[i * bytes ..][0..bytes];
        if (save) @memcpy(saved, row) else @memcpy(row, saved);
    }
}

/// Returns null after the last frame. A failed decode ends the sequence.
pub fn nextFrame(self: *Frames) Error!?Frame {
    if (self.finished) return null;
    self.finished = true;
    const decoder = self.session.decoder;
    var frame: base.FrameConfig = .{};
    const status = decoder.decodeFrameConfig(&frame, &self.input.buf);
    if (status.eql(base.Status.note_end_of_data)) return null;
    if (!status.isOk()) return engine.decodeFailure(status);

    switch (self.previous.disposal()) {
        base.ANIMATION_DISPOSAL__RESTORE_BACKGROUND => {
            const clear = self.buffer.setColorU32ArgbPremulFillRect(self.previous.bounds(), self.previous.backgroundColor());
            if (!clear.isOk()) return engine.decodeFailure(clear);
        },
        base.ANIMATION_DISPOSAL__RESTORE_PREVIOUS => try self.snapshot(self.previous.bounds(), false),
        else => {},
    }
    if (!self.buffer.pixcfg.bounds().containsRect(frame.bounds())) return error.InvalidImage;
    if (frame.disposal() == base.ANIMATION_DISPOSAL__RESTORE_PREVIOUS)
        try self.snapshot(frame.bounds(), true);
    const needed = std.math.cast(usize, decoder.workbufLen().max_incl) orelse return error.MaxSizeExceeded;
    if (needed > self.work.len) self.work = try self.allocator.realloc(self.work, needed);
    const blend: base.PixelBlend = if (frame.overwriteInsteadOfBlend() or frame.index() == 0)
        base.PIXEL_BLEND__SRC
    else
        base.PIXEL_BLEND__SRC_OVER;
    const result = decoder.decodeFrame(&self.buffer, &self.input.buf, blend, self.work, null);
    if (!result.isOk()) return engine.decodeFailure(result);
    self.previous = frame;
    self.finished = false;
    return .{
        .image = self.canvas,
        .index = frame.index(),
        .duration_ms = @intCast(@divTrunc(@max(frame.duration(), 0), base.FLICKS_PER_MILLISECOND)),
    };
}
