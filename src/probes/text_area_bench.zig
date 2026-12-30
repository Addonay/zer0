//! `zig build bench-text -Doptimize=ReleaseFast [-- LINES...]`: how long the
//! document editor takes to open, type, move, scroll and resize, through the
//! whole app on the dummy GPU. Prints the median of each step in microseconds.
const std = @import("std");
const doc = @import("document");
const zer0 = @import("zer0");

const Harness = zer0.testing.Harness(doc.DocumentApp);
const rounds = 9;

fn us(io: std.Io, since: std.Io.Timestamp) u64 {
    return @intCast(@divTrunc(since.durationTo(std.Io.Clock.awake.now(io)).toNanoseconds(), 1000));
}

fn median(io: std.Io, h: *Harness, comptime step: fn (*Harness, usize) anyerror!void) !u64 {
    var times: [rounds]u64 = undefined;
    for (&times, 0..) |*t, i| {
        const from = std.Io.Clock.awake.now(io);
        try step(h, i);
        t.* = us(io, from);
    }
    std.mem.sort(u64, &times, {}, std.sort.asc(u64));
    return times[rounds / 2];
}

const Steps = struct {
    fn typeChar(h: *Harness, _: usize) !void {
        try h.typeText("x");
    }
    fn enter(h: *Harness, _: usize) !void {
        try h.key(.enter, .{});
    }
    fn arrow(h: *Harness, _: usize) !void {
        try h.key(.arrow_right, .{});
    }
    fn arrowBack(h: *Harness, _: usize) !void {
        try h.key(.arrow_left, .{});
    }
    fn paint(h: *Harness, _: usize) !void {
        h.rt.needs_paint = true;
        try h.frame();
    }
    fn page(h: *Harness, _: usize) !void {
        try h.key(.page_down, .{});
    }
    fn resize(h: *Harness, i: usize) !void {
        try h.resize(.init(if (i % 2 == 0) 1000 else 1100, 800));
    }
    fn undo(h: *Harness, _: usize) !void {
        try h.key(.key_z, .{ .ctrl = true });
    }
};

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    var sizes: [8]usize = undefined;
    var n: usize = 0;
    var args = try init.minimal.args.iterateAllocator(init.gpa);
    defer args.deinit();
    _ = args.next();
    while (args.next()) |a| : (n += 1) {
        if (n == sizes.len) break;
        sizes[n] = try std.fmt.parseInt(usize, a, 10);
    }
    if (n == 0) {
        sizes[0..3].* = .{ 100, 1000, 10_000 };
        n = 3;
    }
    std.debug.print("{s:>7} {s:>6} {s:>8} {s:>8} {s:>8} {s:>8} {s:>8} {s:>8} {s:>8} {s:>8} {s:>8} {s:>9}\n", .{ "lines", "KB", "open", "type", "enter", "undo", "arrow", "paint", "page", "resize", "at end", "clear all" });
    for (sizes[0..n]) |lines| {
        const from = std.Io.Clock.awake.now(io);
        var h = try Harness.initWith(std.heap.smp_allocator, io, .init(1100, 800), doc.Options{ .io = io, .lines = lines });
        defer h.deinit();
        const open = us(io, from);
        const kb = h.app().text.items.len / 1024;
        h.handle().focus(.doc);
        try h.frame();
        try h.key(.home, .{ .ctrl = true });
        for (0..3) |_| try h.key(.page_down, .{});
        const typed = try median(io, &h, Steps.typeChar);
        const entered = try median(io, &h, Steps.enter);
        const undone = try median(io, &h, Steps.undo);
        const arrow = try median(io, &h, Steps.arrow);
        const paint = try median(io, &h, Steps.paint);
        const page = try median(io, &h, Steps.page);
        const resized = try median(io, &h, Steps.resize);
        try h.key(.end, .{ .ctrl = true });
        const at_end = try median(io, &h, Steps.arrowBack);
        try h.key(.key_a, .{ .ctrl = true });
        const clear_from = std.Io.Clock.awake.now(io);
        try h.key(.delete, .{});
        const cleared = us(io, clear_from);
        std.debug.print("{d:>7} {d:>6} {d:>8} {d:>8} {d:>8} {d:>8} {d:>8} {d:>8} {d:>8} {d:>8} {d:>8} {d:>9}\n", .{ lines, kb, open, typed, entered, undone, arrow, paint, page, resized, at_end, cleared });
    }
}
