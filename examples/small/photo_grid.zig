//! A page of pictures replaced by another at a press
//! (`zig build run-photo-grid`). Each picture is made and encoded on the fly.
//! The window's cache decodes them off the UI thread and lets go of the ones
//! no longer shown.
const std = @import("std");
const zer0 = @import("zer0");

const per_page = 30;

const PhotoGrid = struct {
    pub const Action = enum { next };

    allocator: std.mem.Allocator,
    /// Encoded pictures of the page in view.
    photos: [per_page][]u8,
    page: zer0.Cell(usize),

    pub fn initWith(allocator: std.mem.Allocator, graph: *zer0.Graph, _: void) !PhotoGrid {
        return .{ .allocator = allocator, .photos = try make(allocator, 0), .page = try .create(graph, 0) };
    }

    pub fn deinit(self: *PhotoGrid) void {
        for (self.photos) |p| self.allocator.free(p);
    }

    fn make(allocator: std.mem.Allocator, page: usize) ![per_page][]u8 {
        var out: [per_page][]u8 = undefined;
        var made: usize = 0;
        errdefer for (out[0..made]) |p| allocator.free(p);
        for (&out, 0..) |*p, i| {
            p.* = try drawing(allocator, page * per_page + i);
            made += 1;
        }
        return out;
    }

    /// An uncompressed 24-bit BMP: rings around a point, in a colour of its own.
    fn drawing(allocator: std.mem.Allocator, seed: usize) ![]u8 {
        const side = 96;
        const head = 54;
        const bytes = try allocator.alloc(u8, head + side * side * 3);
        @memset(bytes[0..head], 0);
        bytes[0..2].* = "BM".*;
        std.mem.writeInt(u32, bytes[2..6], @intCast(bytes.len), .little);
        std.mem.writeInt(u32, bytes[10..14], head, .little);
        std.mem.writeInt(u32, bytes[14..18], 40, .little);
        std.mem.writeInt(i32, bytes[18..22], side, .little);
        std.mem.writeInt(i32, bytes[22..26], side, .little);
        std.mem.writeInt(u16, bytes[26..28], 1, .little);
        std.mem.writeInt(u16, bytes[28..30], 24, .little);
        const s: f32 = @floatFromInt(seed);
        const cx = side * (0.5 + 0.4 * @sin(s * 2.4));
        const cy = side * (0.5 + 0.4 * @cos(s * 1.7));
        for (0..side * side) |i| {
            const x: f32 = @floatFromInt(i % side);
            const y: f32 = @floatFromInt(i / side);
            const wave = 0.5 + 0.5 * @sin(std.math.hypot(x - cx, y - cy) * 0.22);
            const rgb = zer0.core.color.fromHsv(.{ .h = @mod(s * 0.13, 1), .s = 0.55, .v = 0.45 + 0.5 * wave }, 1).toBytes();
            bytes[head + i * 3 ..][0..3].* = .{ rgb[2], rgb[1], rgb[0] };
        }
        return bytes;
    }

    pub fn view(self: *PhotoGrid, v: *zer0.View(Action)) !void {
        const page_number = try v.read(self.page);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(16), .gap = 12 });
        var top = try page.row(.top, .{ .gap = 12, .align_items = .center });
        try top.button(.next, .{ .label = "Next photos", .activate = .next });
        var buf: [32]u8 = undefined;
        try top.label(.number, try std.fmt.bufPrint(&buf, "Page {d}", .{page_number + 1}), .{ .color = .theme(.muted) });
        var area = try page.scroll(.area, .{ .flex_grow = 1, .flex_basis = .{ .px = 0 } });
        var g = try area.grid(.photos, .{ .columns = .autoFill(&.{.minmax(.{ .px = 90 }, .{ .fr = 1 })}), .gap = 8 });
        // `.bytes` are copied for the decoder, so the app may free its own.
        for (self.photos, 0..) |p, i| try g.image(i, .{ .bytes = p }, .{ .width = .fill, .height = .{ .px = 96 }, .fit = .cover, .corner_radius = 6 });
    }

    pub fn onAction(self: *PhotoGrid, _: Action) !void {
        const next = try self.page.get() + 1;
        const photos = try make(self.allocator, next);
        for (self.photos) |p| self.allocator.free(p);
        self.photos = photos;
        try self.page.set(next);
    }
};

pub const main = zer0.entry(PhotoGrid, .{ .title = "Photo grid", .app_id = "zer0-photo-grid", .width = 640, .height = 600 });
