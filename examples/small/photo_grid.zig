//! A page of pictures replaced by another at a press
//! (`zig build run-photo-grid`). Each picture is made and encoded on the fly.
//! The window decodes them on other threads and lets go of the ones no longer
//! shown.
const PhotoGrid = struct {
    const UI = z.UI(PhotoGrid);
    const per_page = 30;

    gpa: std.mem.Allocator = undefined,
    /// Encoded pictures of the page in view.
    photos: std.ArrayList([]u8) = .empty,
    page: usize = 0,

    pub fn onOpen(self: *PhotoGrid, window: *z.Window) void {
        self.gpa = window.app.gpa;
        self.fill() catch |err| std.log.err("no photos: {t}", .{err});
    }

    pub fn onClose(self: *PhotoGrid) void {
        self.empty();
        self.photos.deinit(self.gpa);
    }

    pub fn view(self: *const PhotoGrid, ui: *UI) UI.Node {
        var photos = ui.nodes();
        // `.bytes` are copied for the decoder, so the app may free its own.
        for (self.photos.items) |photo| photos.append(ui.image(.{
            .src = .bytes(photo),
            .decorative = true,
            .fit = .cover,
            .style = s.wFull().h(24).rounded(.md),
        }));
        return ui.col(.{ .style = s.fill().p(4).gap(3), .children = &.{
            ui.row(.{ .style = s.gap(3).items(.center), .children = &.{
                ui.button(.{ .label = "Next photos", .onClick = UI.attempt(next) }),
                ui.text(.{
                    .value = ui.fmt("Page {d}", .{self.page + 1}),
                    .style = s.fg(.muted),
                }),
            } }),
            ui.scroll(.{ .style = s.grow(), .children = &.{ui.grid(.{
                .columns = .autoFill(&.{.minmax(.{ .px = 90 }, .{ .fr = 1 })}),
                .style = s.gap(2),
                .children = photos.all(),
            })} }),
        } });
    }

    fn next(self: *PhotoGrid) !void {
        self.page += 1;
        self.empty();
        try self.fill();
    }

    fn fill(self: *PhotoGrid) !void {
        try self.photos.ensureTotalCapacity(self.gpa, per_page);
        for (0..per_page) |i| {
            self.photos.appendAssumeCapacity(try drawing(self.gpa, self.page * per_page + i));
        }
    }

    fn empty(self: *PhotoGrid) void {
        for (self.photos.items) |photo| self.gpa.free(photo);
        self.photos.clearRetainingCapacity();
    }
};

const side = 96;
const colors = [_]u24{ 0xe5484d, 0xf5a524, 0xffd60a, 0x46a758, 0x3e63dd, 0x8e4ec6, 0xd6409f };
const head = 54;

/// An uncompressed 24-bit BMP: rings around a point, in a colour of its own.
fn drawing(gpa: std.mem.Allocator, seed: usize) ![]u8 {
    const bytes = try gpa.alloc(u8, head + side * side * 3);
    writeHead(bytes);
    const n: f32 = @floatFromInt(seed);
    const cx = side * (0.5 + 0.4 * @sin(n * 2.4));
    const cy = side * (0.5 + 0.4 * @cos(n * 1.7));
    for (0..side * side) |i| {
        const x: f32 = @floatFromInt(i % side);
        const y: f32 = @floatFromInt(i / side);
        const wave = 0.5 + 0.5 * @sin(std.math.hypot(x - cx, y - cy) * 0.22);
        const color = colors[seed % colors.len];
        const rgb = z.Color.hex(color).lerp(.hex(0x1b2136), wave * 0.7).toBytes();
        bytes[head + i * 3 ..][0..3].* = .{ rgb[2], rgb[1], rgb[0] };
    }
    return bytes;
}

fn writeHead(bytes: []u8) void {
    @memset(bytes[0..head], 0);
    bytes[0..2].* = "BM".*;
    std.mem.writeInt(u32, bytes[2..6], @intCast(bytes.len), .little);
    std.mem.writeInt(u32, bytes[10..14], head, .little);
    std.mem.writeInt(u32, bytes[14..18], 40, .little);
    std.mem.writeInt(i32, bytes[18..22], side, .little);
    std.mem.writeInt(i32, bytes[22..26], side, .little);
    std.mem.writeInt(u16, bytes[26..28], 1, .little);
    std.mem.writeInt(u16, bytes[28..30], 24, .little);
}
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-photo-grid" });
    defer app.deinit();

    var photoGrid: PhotoGrid = .{};
    _ = try app.open(&photoGrid, .{ .title = "Photo grid", .width = 640, .height = 600 });
    try app.run();
}
