//! `zig build bench-widgets -Doptimize=ReleaseFast`: CPU time of a frame of the
//! widgets page (`examples/widgets.zig`) by phase, on the dummy GPU, while one
//! thing happens over and over. Medians in microseconds; "layouts" is per step.
const std = @import("std");
const gallery = @import("widgets");
const zer0 = @import("zer0");

const Harness = zer0.testing.Harness(gallery.Gallery);
const Profile = std.meta.Child(std.meta.Child(@FieldType(Harness.Runtime, "profile")));
const rounds = 60;

fn nowNs(io: std.Io) i64 {
    return @intCast(std.Io.Clock.awake.now(io).nanoseconds);
}

fn wheel(h: *Harness, dy: f32) !void {
    try h.rt.handlePointer(.{ .kind = .wheel, .position = h.pointer, .wheel_dy = dy, .timestamp_ns = h.now_ns });
}

const Steps = struct {
    fn repaint(h: *Harness, _: usize) !void {
        h.rt.needs_paint = true;
        try h.advance(16);
    }
    /// The pointer crosses the page, over cards, buttons and text.
    fn hover(h: *Harness, i: usize) !void {
        h.pointer = .init(60 + @as(f32, @floatFromInt((i * 37) % 1000)), 120 + @as(f32, @floatFromInt((i * 23) % 600)));
        try h.rt.handlePointer(.{ .kind = .move, .position = h.pointer, .timestamp_ns = h.now_ns });
        try h.advance(16);
    }
    fn scroll(h: *Harness, i: usize) !void {
        try wheel(h, if (i % 30 < 15) 1 else -1);
        try h.advance(16);
    }
    fn typing(h: *Harness, _: usize) !void {
        try h.rt.handleChar('x');
        try h.advance(16);
    }
    /// Colours change everywhere, sizes nowhere.
    fn theme(h: *Harness, _: usize) !void {
        const app = h.app();
        app.dark = !app.dark;
        try app.version.set(try app.version.get() +% 1);
        try h.advance(16);
    }
    /// The divider follows the pointer.
    fn divider(h: *Harness, i: usize) !void {
        h.pointer.x += if (i % 40 < 20) 3 else -3;
        try h.rt.handlePointer(.{ .kind = .move, .position = h.pointer, .timestamp_ns = h.now_ns });
        try h.advance(16);
    }
    fn resize(h: *Harness, i: usize) !void {
        try h.resize(.init(if (i % 2 == 0) 1190 else 1200, 900));
    }
};

fn run(io: std.Io, h: *Harness, name: []const u8, step: *const fn (*Harness, usize) anyerror!void) !void {
    const phases = comptime std.enums.values(@typeInfo(@TypeOf(Profile.add)).@"fn".param_types[1].?);
    var times: [phases.len + 1][rounds]u64 = undefined;
    const layouts_before = h.rt.host.layout.stats.layout_runs;
    var batches: u64 = 0;
    for (0..rounds) |i| {
        var prof = Profile.init(io);
        h.rt.profile = &prof;
        defer h.rt.profile = null;
        const from = nowNs(io);
        try step(h, i);
        times[phases.len][i] = @intCast(nowNs(io) - from);
        for (phases, 0..) |p, k| times[k][i] = prof.ns[@backingInt(p)];
        batches = prof.batches;
    }
    std.debug.print("{s:<9}", .{name});
    for (&times, 0..) |*t, k| {
        std.mem.sort(u64, t, {}, std.sort.asc(u64));
        if (k == 0) continue; // input is handled outside the runtime's phases
        if (k == phases.len - 1) continue; // nothing is submitted
        std.debug.print(" {d:>8}", .{t[rounds / 2] / 1000});
    }
    std.debug.print(" {d:>8.1} {d:>8}\n", .{ @as(f64, @floatFromInt(h.rt.host.layout.stats.layout_runs - layouts_before)) / rounds, batches });
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const from = nowNs(io);
    var h = try Harness.initWith(std.heap.smp_allocator, io, .init(1200, 900), gallery.Options{});
    defer h.deinit();
    std.debug.print("first frame {d} us, {d} nodes\n", .{ @divTrunc(nowNs(io) - from, 1000), h.rt.host.tree.hot.items.len });
    std.debug.print("{s:<9} {s:>8} {s:>8} {s:>8} {s:>8} {s:>8} {s:>8} {s:>8}\n", .{ "", "build", "layout", "scene", "upload", "whole", "layouts", "batches" });
    try run(io, &h, "repaint", Steps.repaint);
    try run(io, &h, "hover", Steps.hover);
    h.pointer = .init(20, 450);
    try run(io, &h, "scroll", Steps.scroll);
    // Other things on the page have the key `.name` too.
    _ = h.rt.host.focus.setFocus(&h.rt.host.tree, try h.find(.{ .name_form, .name }));
    try h.frame();
    try run(io, &h, "typing", Steps.typing);
    if (h.app().name_len == 0) return error.NothingTyped;
    try run(io, &h, "theme", Steps.theme);
    try run(io, &h, "repaint", Steps.repaint);
    const bar = try h.rectOf(.divider);
    try h.moveTo(.init(bar.origin.x + 3, bar.origin.y + 40));
    try h.press(0, .{});
    try run(io, &h, "divider", Steps.divider);
    try h.release(0, .{});
    if ((try h.rectOf(.divider)).origin.x == bar.origin.x) return error.DividerStuck;
    try run(io, &h, "resize", Steps.resize);
}
