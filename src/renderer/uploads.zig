//! Pixels on their way to the GPU. Everything that changed since the last frame,
//! letters and pictures, goes through one staging buffer that is as large as
//! that, so a picture needs no buffer of its own.
const std = @import("std");
const gpu = @import("gpu");

pub const Uploads = struct {
    /// A buffer up to this size stays for the next frame. A larger one stays
    /// only while large uploads follow each other, as those of a video do.
    const kept = 4 * 1024 * 1024;
    const smallest = 64 * 1024;
    /// Where the pixels of a copy may begin, for any format.
    const alignment = 16;

    buffer: gpu.Buffer = .invalid,
    size: usize = 0,
    /// What the upload before this one needed.
    last_need: usize = 0,
    /// Its pixels have to stay until `send`.
    pending: std.ArrayList(Copy) = .empty,

    pub const Copy = struct {
        image: gpu.Image,
        x: u32 = 0,
        y: u32,
        width: u32,
        height: u32,
        bytes_per_row: u32,
        pixels: []const u8,
    };

    pub fn deinit(self: *Uploads, allocator: std.mem.Allocator, dev: *gpu.Device) void {
        self.releaseGpu(dev);
        self.pending.deinit(allocator);
    }

    pub fn releaseGpu(self: *Uploads, dev: *gpu.Device) void {
        if (self.buffer != .invalid) dev.destroy(self.buffer);
        self.buffer = .invalid;
        self.size = 0;
    }

    pub fn add(self: *Uploads, allocator: std.mem.Allocator, copy: Copy) !void {
        try self.pending.append(allocator, copy);
    }

    /// Give the GPU all of it, once in a frame and before its pass. After an
    /// error nothing was sent, and the pixels have to be added again.
    pub fn send(self: *Uploads, dev: *gpu.Device) !void {
        defer self.pending.clearRetainingCapacity();
        const need = self.needed();
        if (need == 0) return;
        try self.reserve(dev, need);

        // A buffer is not written to once something was copied from it.
        var at: usize = 0;
        for (self.pending.items) |copy| {
            dev.writeBuffer(self.buffer, at, copy.pixels);
            at += room(copy);
        }
        at = 0;
        for (self.pending.items) |copy| {
            dev.copyBufferToImage(.{
                .src = self.buffer,
                .src_offset = at,
                .dst = copy.image,
                .region = .{ .x = copy.x, .y = copy.y, .width = copy.width, .height = copy.height },
                .layout = .{ .bytes_per_row = copy.bytes_per_row },
            });
            at += room(copy);
        }

        // The device lets go of it when the GPU is done with the frame.
        if (self.size > kept and self.last_need <= kept) self.releaseGpu(dev);
        self.last_need = need;
    }

    fn needed(self: *const Uploads) usize {
        var total: usize = 0;
        for (self.pending.items) |copy| total += room(copy);
        return total;
    }

    fn room(copy: Copy) usize {
        return std.mem.alignForward(usize, copy.pixels.len, alignment);
    }

    fn reserve(self: *Uploads, dev: *gpu.Device, need: usize) !void {
        if (need <= self.size) return;
        const size = if (need > kept) need else try std.math.ceilPowerOfTwo(usize, @max(need, smallest));
        const buffer = try dev.createBuffer(.{
            .size = size,
            .usage = .{ .staging = true, .copy_src = true, .writes = .transient },
            .label = "zer0_uploads",
        });
        self.releaseGpu(dev);
        self.buffer = buffer;
        self.size = size;
    }
};

test "the buffer grows with what changed, and a large one goes again" {
    const t = std.testing;
    var dev = try gpu.Device.init(t.allocator, .{ .backend = .dummy });
    defer dev.deinit();
    var uploads: Uploads = .{};
    defer uploads.deinit(t.allocator, &dev);

    const side = 1200;
    const image = try dev.createImage(.{
        .width = side,
        .height = side,
        .format = .rgba8,
        .usage = .{ .writes = .copy },
    });
    defer dev.destroy(image);
    const pixels = try t.allocator.alloc(u8, side * side * 4);
    defer t.allocator.free(pixels);
    @memset(pixels, 0);

    const Send = struct {
        fn rows(up: *Uploads, device: *gpu.Device, to: gpu.Image, from: []const u8, count: u32) !void {
            // Two of them, so that one begins after the other.
            for (0..2) |i| try up.add(t.allocator, .{
                .image = to,
                .y = @intCast(i * count),
                .width = side,
                .height = count,
                .bytes_per_row = side * 4,
                .pixels = from[i * count * side * 4 ..][0 .. count * side * 4],
            });
            try up.send(device);
            device.commit();
        }
    };

    try uploads.send(&dev);
    try t.expectEqual(0, uploads.size);
    try Send.rows(&uploads, &dev, image, pixels, 1);
    try t.expectEqual(Uploads.smallest, uploads.size);
    try Send.rows(&uploads, &dev, image, pixels, 20);
    try t.expectEqual(256 * 1024, uploads.size);

    // One large picture leaves nothing behind. From the second on it stays.
    try Send.rows(&uploads, &dev, image, pixels, side / 2);
    try t.expectEqual(0, uploads.size);
    try Send.rows(&uploads, &dev, image, pixels, side / 2);
    const large = uploads.size;
    try t.expectEqual(pixels.len, large);
    try Send.rows(&uploads, &dev, image, pixels, side / 2);
    try t.expectEqual(large, uploads.size);
    try Send.rows(&uploads, &dev, image, pixels, 1);
    try Send.rows(&uploads, &dev, image, pixels, 1);
    try t.expectEqual(0, uploads.size);
    try t.expectEqual(0, uploads.pending.items.len);
}
