//! Xcursor theme loading for Wayland compositors without cursor-shape-v1.
//! Finds a cursor in the user's theme (XCURSOR_THEME, following `Inherits`
//! in index.theme), picks the image nearest the wanted size and returns its
//! first frame as premultiplied ARGB, ready for a wl_shm buffer.
const std = @import("std");
const sys = @import("sys.zig");

pub const Image = struct {
    width: u32,
    height: u32,
    hot_x: u32,
    hot_y: u32,
    /// Premultiplied ARGB, row-major, `width * height` pixels.
    pixels: []u32,

    pub fn deinit(self: Image, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
    }
};

/// The user's cursor size in logical pixels.
pub fn userSize() u32 {
    const v = sys.env("XCURSOR_SIZE") orelse return 24;
    const n = std.fmt.parseInt(u32, v, 10) catch return 24;
    return if (n == 0 or n > 512) 24 else n;
}

/// Load `names` (tried in order) from the user's theme at `size` device pixels.
pub fn load(allocator: std.mem.Allocator, names: []const []const u8, size: u32) ?Image {
    const theme = sys.env("XCURSOR_THEME") orelse "default";
    for (names) |name| {
        if (loadFromTheme(allocator, theme, name, size, 0)) |img| return img;
        if (!std.mem.eql(u8, theme, "default")) {
            if (loadFromTheme(allocator, "default", name, size, 0)) |img| return img;
        }
    }
    return null;
}

fn loadFromTheme(allocator: std.mem.Allocator, theme: []const u8, name: []const u8, size: u32, depth: u8) ?Image {
    var dirs_buf: [8][]const u8 = undefined;
    var home_buf: [2][512]u8 = undefined;
    const dirs = searchDirs(&dirs_buf, &home_buf);
    var path: [1024]u8 = undefined;
    for (dirs) |dir| {
        const p = std.fmt.bufPrintSentinel(&path, "{s}/{s}/cursors/{s}", .{ dir, theme, name }, 0) catch continue;
        const bytes = readFile(allocator, p, 8 << 20) orelse continue;
        defer allocator.free(bytes);
        if (parse(allocator, bytes, size)) |img| return img;
    }
    if (depth >= 4) return null;
    for (dirs) |dir| {
        const p = std.fmt.bufPrintSentinel(&path, "{s}/{s}/index.theme", .{ dir, theme }, 0) catch continue;
        const bytes = readFile(allocator, p, 64 << 10) orelse continue;
        defer allocator.free(bytes);
        var lines = std.mem.splitScalar(u8, bytes, '\n');
        while (lines.next()) |line| {
            const rest = stripPrefix(std.mem.trim(u8, line, " \t\r"), "Inherits") orelse continue;
            const value = stripPrefix(std.mem.trimStart(u8, rest, " \t"), "=") orelse continue;
            var parents = std.mem.tokenizeAny(u8, value, ",; \t");
            while (parents.next()) |parent| {
                if (std.mem.eql(u8, parent, theme)) continue;
                if (loadFromTheme(allocator, parent, name, size, depth + 1)) |img| return img;
            }
        }
        return null;
    }
    return null;
}

fn stripPrefix(s: []const u8, prefix: []const u8) ?[]const u8 {
    return if (std.mem.startsWith(u8, s, prefix)) s[prefix.len..] else null;
}

fn searchDirs(out: *[8][]const u8, home_buf: *[2][512]u8) []const []const u8 {
    var n: usize = 0;
    if (sys.env("XCURSOR_PATH")) |list| {
        var it = std.mem.tokenizeScalar(u8, list, ':');
        while (it.next()) |d| {
            if (n == out.len) break;
            out[n] = d;
            n += 1;
        }
        return out[0..n];
    }
    if (sys.env("XDG_DATA_HOME")) |d| {
        out[n] = std.fmt.bufPrint(&home_buf[0], "{s}/icons", .{d}) catch "";
        n += 1;
    } else if (sys.env("HOME")) |h| {
        out[n] = std.fmt.bufPrint(&home_buf[0], "{s}/.local/share/icons", .{h}) catch "";
        n += 1;
    }
    if (sys.env("HOME")) |h| {
        out[n] = std.fmt.bufPrint(&home_buf[1], "{s}/.icons", .{h}) catch "";
        n += 1;
    }
    for ([_][]const u8{ "/usr/share/icons", "/usr/share/pixmaps", "/usr/local/share/icons" }) |d| {
        out[n] = d;
        n += 1;
    }
    return out[0..n];
}

fn readFile(allocator: std.mem.Allocator, path: [*:0]const u8, limit: usize) ?[]u8 {
    const fd = std.c.open(path, .{ .CLOEXEC = true });
    if (fd < 0) return null;
    defer sys.closeFd(fd);
    var list: std.ArrayList(u8) = .empty;
    var buf: [16 * 1024]u8 = undefined;
    while (true) {
        const n = std.c.read(fd, &buf, buf.len);
        if (n < 0) {
            if (std.c._errno().* == @backingInt(std.c.E.INTR)) continue;
            break;
        }
        if (n == 0) return list.toOwnedSlice(allocator) catch null;
        if (list.items.len + @as(usize, @intCast(n)) > limit) break;
        list.appendSlice(allocator, buf[0..@intCast(n)]) catch break;
    }
    list.deinit(allocator);
    return null;
}

const image_chunk: u32 = 0xfffd0002;

/// Parse an Xcursor file and copy the first frame of the size nearest `size`.
pub fn parse(allocator: std.mem.Allocator, bytes: []const u8, size: u32) ?Image {
    const r = Reader{ .bytes = bytes };
    if (!std.mem.startsWith(u8, bytes, "Xcur")) return null;
    const header = r.u(4) orelse return null;
    const ntoc = r.u(12) orelse return null;
    if (ntoc > 4096) return null;
    var best: ?u32 = null;
    var best_size: u32 = 0;
    for (0..ntoc) |i| {
        const entry = header + @as(u32, @intCast(i)) * 12;
        if ((r.u(entry) orelse return null) != image_chunk) continue;
        const nominal = r.u(entry + 4) orelse return null;
        const dist = @max(nominal, size) - @min(nominal, size);
        if (best == null or dist < @max(best_size, size) - @min(best_size, size)) {
            best = r.u(entry + 8) orelse return null;
            best_size = nominal;
        }
    }
    const pos = best orelse return null;
    if ((r.u(pos + 4) orelse return null) != image_chunk) return null;
    const w = r.u(pos + 16) orelse return null;
    const h = r.u(pos + 20) orelse return null;
    if (w == 0 or h == 0 or w > 1024 or h > 1024) return null;
    const data = pos + (r.u(pos) orelse return null);
    const count = w * h;
    if (@as(u64, data) + @as(u64, count) * 4 > bytes.len) return null;
    const pixels = allocator.alloc(u32, count) catch return null;
    for (pixels, 0..) |*px, i| px.* = std.mem.readInt(u32, bytes[data + i * 4 ..][0..4], .little);
    return .{
        .width = w,
        .height = h,
        .hot_x = @min(r.u(pos + 24) orelse 0, w - 1),
        .hot_y = @min(r.u(pos + 28) orelse 0, h - 1),
        .pixels = pixels,
    };
}

const Reader = struct {
    bytes: []const u8,

    fn u(self: Reader, off: u32) ?u32 {
        if (@as(u64, off) + 4 > self.bytes.len) return null;
        return std.mem.readInt(u32, self.bytes[off..][0..4], .little);
    }
};

test "xcursor parser picks the nearest size" {
    var file: std.ArrayList(u8) = .empty;
    defer file.deinit(std.testing.allocator);
    const a = std.testing.allocator;
    const put = struct {
        fn f(l: *std.ArrayList(u8), v: u32) void {
            var b: [4]u8 = undefined;
            std.mem.writeInt(u32, &b, v, .little);
            l.appendSlice(std.testing.allocator, &b) catch unreachable;
        }
    }.f;
    try file.appendSlice(a, "Xcur");
    for ([_]u32{ 16, 0x10000, 2 }) |v| put(&file, v);
    const img0: u32 = 16 + 2 * 12;
    const img1: u32 = img0 + 36 + 4;
    for ([_]u32{ image_chunk, 24, img0, image_chunk, 48, img1 }) |v| put(&file, v);
    for ([_]u32{ 36, image_chunk, 24, 1, 1, 1, 0, 0, 0, 0xff00ff00 }) |v| put(&file, v);
    for ([_]u32{ 36, image_chunk, 48, 1, 2, 1, 1, 0, 0, 0xffff0000, 0xff0000ff }) |v| put(&file, v);
    const big = parse(a, file.items, 40).?;
    defer big.deinit(a);
    try std.testing.expectEqual(@as(u32, 2), big.width);
    try std.testing.expectEqual(@as(u32, 1), big.hot_x);
    try std.testing.expectEqual(@as(u32, 0xff0000ff), big.pixels[1]);
    const small = parse(a, file.items, 20).?;
    defer small.deinit(a);
    try std.testing.expectEqual(@as(u32, 0xff00ff00), small.pixels[0]);
    try std.testing.expect(parse(a, file.items[0..30], 24) == null);
}
