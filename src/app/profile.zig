//! `ZER0_PROFILE` (PLAN F.1): where each frame's time goes, printed as one line
//! per presented frame, so optimisation can be measured before and after.
//!
//! ```
//! PROFILE frame=12 events=0.041ms build=0.310ms layout=0.122ms scene=0.205ms upload=0.088ms submit=1.902ms layouts=1 nodes=143 batches=37
//! ```
//!
//! `events` is the input handled since the last frame; `build` runs timers,
//! commands and view rebuilds; `layout` lays the tree out; `scene` turns it
//! into paint operations; `upload` batches them into vertices and sends the
//! glyph atlas; `submit` records the GPU pass and presents.
const std = @import("std");

pub const Phase = enum { events, build, layout, scene, upload, submit };

pub const Profile = struct {
    io: std.Io,
    ns: [std.enums.values(Phase).len]u64 = @splat(0),
    layouts: u64 = 0,
    batches: u64 = 0,

    pub fn init(io: std.Io) Profile {
        return .{ .io = io };
    }

    pub fn now(self: *const Profile) i64 {
        return @intCast(std.Io.Clock.awake.now(self.io).nanoseconds);
    }

    /// Count the time since `since` (from `now`) towards `phase`.
    pub fn add(self: *Profile, phase: Phase, since: i64) void {
        self.ns[@backingInt(phase)] += @intCast(@max(0, self.now() - since));
    }

    /// The frame's line, then start the next frame from zero.
    pub fn finish(self: *Profile, out: *std.Io.Writer, frame: u64, nodes: usize) void {
        out.print("PROFILE frame={d}", .{frame}) catch {};
        for (std.enums.values(Phase)) |p| out.print(" {s}={d:.3}ms", .{ @tagName(p), @as(f64, @floatFromInt(self.ns[@backingInt(p)])) / std.time.ns_per_ms }) catch {};
        out.print(" layouts={d} nodes={d} batches={d}\n", .{ self.layouts, nodes, self.batches }) catch {};
        out.flush() catch {};
        self.* = .{ .io = self.io };
    }
};

/// Start timing when profiling, 0 otherwise.
pub fn mark(p: ?*Profile) i64 {
    return if (p) |x| x.now() else 0;
}

pub fn add(p: ?*Profile, phase: Phase, since: i64) void {
    if (p) |x| x.add(phase, since);
}

test "a frame's line names every phase and resets" {
    var prof = Profile.init(std.testing.io);
    const t = prof.now();
    prof.add(.layout, t - 2 * std.time.ns_per_ms);
    prof.layouts = 1;
    prof.batches = 9;
    var buf: [256]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    prof.finish(&w, 3, 40);
    const line = w.buffered();
    try std.testing.expect(std.mem.startsWith(u8, line, "PROFILE frame=3 events=0.000ms build=0.000ms layout=2."));
    try std.testing.expect(std.mem.endsWith(u8, line, " layouts=1 nodes=40 batches=9\n"));
    try std.testing.expectEqual(@as(u64, 0), prof.ns[@backingInt(Phase.layout)]);
}
