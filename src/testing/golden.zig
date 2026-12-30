//! Compare a captured frame with a PNG kept in the repository.
//!
//! Set `ZER0_UPDATE_GOLDENS=1` to write the captures as the new goldens
//! instead of comparing. A failed comparison leaves `<name>.actual.png` and
//! `<name>.diff.png` beside the golden, the diff showing mismatches in red.
const std = @import("std");
const png = @import("png.zig");

pub const Tolerance = struct {
    /// Largest difference in any channel, 0 to 255, that still counts as equal.
    channel: u8 = 6,
    /// Share of pixels allowed to differ by more than that. Text antialiasing
    /// moves by a pixel between drivers.
    max_bad: f32 = 0.002,
};

pub const Result = struct {
    bad: usize,
    total: usize,
    worst: u8,

    pub fn ok(r: Result, t: Tolerance) bool {
        return @as(f32, @floatFromInt(r.bad)) <= t.max_bad * @as(f32, @floatFromInt(r.total));
    }
};

pub const Error = error{ GoldenMismatch, GoldenSizeMismatch, GoldenMissing };

/// Whether the environment asks for goldens to be rewritten.
pub fn updateRequested() bool {
    const v = std.c.getenv("ZER0_UPDATE_GOLDENS") orelse return false;
    const s = std.mem.span(v);
    return s.len > 0 and !std.mem.eql(u8, s, "0");
}

/// Count pixels of `a` and `b` further apart than `t.channel`. When `diff`
/// is given it receives a picture of where they are.
pub fn compare(a: png.Image, b: png.Image, t: Tolerance, diff: ?[]u8) Result {
    std.debug.assert(a.width == b.width and a.height == b.height);
    var r: Result = .{ .bad = 0, .total = @as(usize, a.width) * a.height, .worst = 0 };
    for (0..r.total) |i| {
        const pa = a.pixels[i * 4 ..][0..4];
        const pb = b.pixels[i * 4 ..][0..4];
        var d: u8 = 0;
        for (pa, pb) |x, y| d = @max(d, if (x > y) x - y else y - x);
        r.worst = @max(r.worst, d);
        const bad = d > t.channel;
        if (bad) r.bad += 1;
        if (diff) |out| {
            // Matching pixels stay as a faint copy so the picture can be read.
            const g: u8 = @intCast((@as(u16, pa[0]) + pa[1] + pa[2]) / 12);
            out[i * 4 ..][0..4].* = if (bad) .{ 255, 0, 0, 255 } else .{ g, g, g, 255 };
        }
    }
    return r;
}

/// Compare `actual` with the golden at `path`, relative to `dir`, or write it
/// there when `updateRequested()`.
pub fn expectMatches(allocator: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, path: []const u8, actual: png.Image, t: Tolerance) !void {
    if (updateRequested()) {
        if (std.fs.path.dirname(path)) |parent| try dir.createDirPath(io, parent);
        const file = try png.encode(allocator, actual);
        defer allocator.free(file);
        try dir.writeFile(io, .{ .sub_path = path, .data = file });
        std.debug.print("golden written: {s}\n", .{path});
        return;
    }
    const bytes = dir.readFileAlloc(io, path, allocator, .limited(64 << 20)) catch |err| switch (err) {
        error.FileNotFound => {
            std.debug.print("golden missing: {s} (run with ZER0_UPDATE_GOLDENS=1 to create it)\n", .{path});
            return error.GoldenMissing;
        },
        else => return err,
    };
    defer allocator.free(bytes);
    var want = try png.decode(allocator, bytes);
    defer want.deinit(allocator);
    if (want.width != actual.width or want.height != actual.height) {
        std.debug.print("golden {s} is {d}x{d}, capture is {d}x{d}\n", .{ path, want.width, want.height, actual.width, actual.height });
        try writeBeside(allocator, io, dir, path, ".actual.png", actual);
        return error.GoldenSizeMismatch;
    }
    const diff = try allocator.alloc(u8, actual.pixels.len);
    defer allocator.free(diff);
    const r = compare(want, actual, t, diff);
    if (r.ok(t)) return;
    std.debug.print("golden {s}: {d} of {d} pixels differ by more than {d} (worst {d})\n", .{ path, r.bad, r.total, t.channel, r.worst });
    try writeBeside(allocator, io, dir, path, ".actual.png", actual);
    try writeBeside(allocator, io, dir, path, ".diff.png", .{ .width = actual.width, .height = actual.height, .pixels = diff });
    return error.GoldenMismatch;
}

fn writeBeside(allocator: std.mem.Allocator, io: std.Io, dir: std.Io.Dir, path: []const u8, comptime suffix: []const u8, img: png.Image) !void {
    const stem = if (std.mem.endsWith(u8, path, ".png")) path[0 .. path.len - 4] else path;
    const name = try std.mem.concat(allocator, u8, &.{ stem, suffix });
    defer allocator.free(name);
    const file = try png.encode(allocator, img);
    defer allocator.free(file);
    try dir.writeFile(io, .{ .sub_path = name, .data = file });
    std.debug.print("  wrote {s}\n", .{name});
}

test "comparison counts only pixels past the tolerance" {
    var a = [_]u8{ 10, 10, 10, 255, 200, 0, 0, 255 };
    var b = [_]u8{ 14, 10, 10, 255, 0, 0, 0, 255 };
    const ia: png.Image = .{ .width = 2, .height = 1, .pixels = &a };
    const ib: png.Image = .{ .width = 2, .height = 1, .pixels = &b };
    var diff: [8]u8 = undefined;
    const r = compare(ia, ib, .{ .channel = 6 }, &diff);
    try std.testing.expectEqual(@as(usize, 1), r.bad);
    try std.testing.expectEqual(@as(u8, 200), r.worst);
    try std.testing.expect(!r.ok(.{ .max_bad = 0.1 }));
    try std.testing.expect(r.ok(.{ .max_bad = 0.5 }));
    try std.testing.expectEqual(@as(u8, 255), diff[4]);
}
