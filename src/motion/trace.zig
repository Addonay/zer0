//! Bounded motion trace ring buffer implementing the trace schema from
//! spec/28-motion-review.md so discontinuities, owner transfers, stalls, and
//! termination causes can be inspected numerically without unbounded memory.
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");

pub const TraceRecord = struct {
    scene_version: u64 = 0,
    frame_number: u64 = 0,
    first_affected_frame: u64 = 0,
    input_time_s: f64 = 0,
    presentation_time_s: f64 = 0,
    key: ids.TrackKey = .{},
    source: f64 = 0,
    target: f64 = 0,
    value: f64 = 0,
    velocity: f64 = 0,
    bounds: core.geometry.Rect = core.geometry.Rect.zero,
    clipped: bool = false,
    layer_owner: u32 = 0,
    cause: ids.TerminationCause = .active,
};

pub const MotionTrace = struct {
    allocator: std.mem.Allocator,
    ring: []TraceRecord,
    head: usize = 0,
    count: usize = 0,
    dropped: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, capacity: usize) !MotionTrace {
        const cap = @max(capacity, 1);
        return .{
            .allocator = allocator,
            .ring = try allocator.alloc(TraceRecord, cap),
        };
    }

    pub fn deinit(self: *MotionTrace) void {
        self.allocator.free(self.ring);
        self.* = undefined;
    }

    pub fn clear(self: *MotionTrace) void {
        self.head = 0;
        self.count = 0;
        self.dropped = 0;
    }

    pub fn push(self: *MotionTrace, rec: TraceRecord) void {
        self.ring[self.head] = rec;
        self.head = (self.head + 1) % self.ring.len;
        if (self.count < self.ring.len) {
            self.count += 1;
        } else {
            self.dropped += 1;
        }
    }

    pub fn at(self: *const MotionTrace, oldest_index: usize) ?TraceRecord {
        if (oldest_index >= self.count) return null;
        const start = (self.head + self.ring.len - self.count) % self.ring.len;
        return self.ring[(start + oldest_index) % self.ring.len];
    }

    pub fn latest(self: *const MotionTrace) ?TraceRecord {
        if (self.count == 0) return null;
        return self.at(self.count - 1);
    }

    pub fn formatExcerpt(self: *const MotionTrace, buf: []u8, max_rows: usize) []const u8 {
        var stream = std.Io.Writer.fixed(buf);
        const start = if (self.count > max_rows) self.count - max_rows else 0;
        for (start..self.count) |i| {
            const r = self.at(i).?;
            stream.print(
                "f={d} t={d:.4} ch={d} x={d:.4} v={d:.4} tgt={d:.4} cause={s}\n",
                .{
                    r.frame_number,
                    r.presentation_time_s,
                    @intFromEnum(r.key.channel),
                    r.value,
                    r.velocity,
                    r.target,
                    @tagName(r.cause),
                },
            ) catch break;
        }
        return stream.buffered();
    }
};

test "motion trace bounds memory, preserves FIFO order, and formats numeric excerpts" {
    var tr = try MotionTrace.init(std.testing.allocator, 3);
    defer tr.deinit();
    for (0..5) |i| {
        tr.push(.{
            .frame_number = i,
            .presentation_time_s = @as(f64, @floatFromInt(i)) * 0.016,
            .value = @floatFromInt(i),
            .target = 10,
            .cause = if (i == 4) .settled else .active,
        });
    }
    try std.testing.expectEqual(@as(usize, 3), tr.count);
    try std.testing.expectEqual(@as(u64, 2), tr.dropped);
    try std.testing.expectEqual(@as(u64, 2), tr.at(0).?.frame_number);
    try std.testing.expectEqual(@as(u64, 4), tr.latest().?.frame_number);

    var buf: [256]u8 = undefined;
    const text = tr.formatExcerpt(&buf, 2);
    try std.testing.expect(std.mem.indexOf(u8, text, "settled") != null);
}
