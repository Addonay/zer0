//! Interaction sample recorder and deterministic binary replay harness
//! (spec/27-physics.md) enabling exact reproduction of drags, flings, pauses,
//! and window resizes across refresh rates.
const std = @import("std");
const errors = @import("../../motion/errors.zig");

pub const EventKind = enum(u8) {
    pointer_down = 1,
    pointer_move = 2,
    pointer_up = 3,
    pointer_cancel = 4,
    resize = 5,
    pause = 6,
    resume_evt = 7,
};

pub const InputSample = struct {
    time_s: f64,
    kind: EventKind,
    x: f64 = 0,
    y: f64 = 0,
};

pub const ReplayLog = struct {
    allocator: std.mem.Allocator,
    samples: std.ArrayList(InputSample) = .empty,
    seed: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, seed: u64) ReplayLog {
        return .{ .allocator = allocator, .seed = seed };
    }

    pub fn deinit(self: *ReplayLog) void {
        self.samples.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn record(self: *ReplayLog, sample: InputSample) errors.Error!void {
        if (!std.math.isFinite(sample.time_s) or !std.math.isFinite(sample.x) or !std.math.isFinite(sample.y)) {
            return error.NonFiniteInput;
        }
        try self.samples.append(self.allocator, sample);
    }

    /// Encode header (`Z0MR` + version + seed + count) and samples into bytes.
    pub fn encode(self: *const ReplayLog, allocator: std.mem.Allocator) ![]u8 {
        const header_len: usize = 4 + 4 + 8 + 4;
        const entry_len: usize = 8 + 1 + 8 + 8;
        const buf = try allocator.alloc(u8, header_len + self.samples.items.len * entry_len);
        @memcpy(buf[0..4], "Z0MR");
        std.mem.writeInt(u32, buf[4..8], 1, .little);
        std.mem.writeInt(u64, buf[8..16], self.seed, .little);
        std.mem.writeInt(u32, buf[16..20], @intCast(self.samples.items.len), .little);
        var off = header_len;
        for (self.samples.items) |s| {
            std.mem.writeInt(u64, buf[off..][0..8], @bitCast(s.time_s), .little);
            buf[off + 8] = @backingInt(s.kind);
            std.mem.writeInt(u64, buf[off + 9 ..][0..8], @bitCast(s.x), .little);
            std.mem.writeInt(u64, buf[off + 17 ..][0..8], @bitCast(s.y), .little);
            off += entry_len;
        }
        return buf;
    }

    pub fn decode(allocator: std.mem.Allocator, bytes: []const u8) !ReplayLog {
        const header_len: usize = 4 + 4 + 8 + 4;
        const entry_len: usize = 8 + 1 + 8 + 8;
        if (bytes.len < header_len or !std.mem.eql(u8, bytes[0..4], "Z0MR")) return error.InvalidParameters;
        if (std.mem.readInt(u32, bytes[4..8], .little) != 1) return error.InvalidParameters;
        const seed = std.mem.readInt(u64, bytes[8..16], .little);
        const count = std.mem.readInt(u32, bytes[16..20], .little);
        if (bytes.len != header_len + @as(usize, count) * entry_len) return error.InvalidRange;

        var log = ReplayLog.init(allocator, seed);
        errdefer log.deinit();
        var off = header_len;
        for (0..count) |_| {
            const t: f64 = @bitCast(std.mem.readInt(u64, bytes[off..][0..8], .little));
            const kind: EventKind = @fromBackingInt(@intCast(bytes[off + 8]));
            const x: f64 = @bitCast(std.mem.readInt(u64, bytes[off + 9 ..][0..8], .little));
            const y: f64 = @bitCast(std.mem.readInt(u64, bytes[off + 17 ..][0..8], .little));
            try log.record(.{ .time_s = t, .kind = kind, .x = x, .y = y });
            off += entry_len;
        }
        return log;
    }
};

test "replay log round-trips interaction samples cleanly" {
    var log = ReplayLog.init(std.testing.allocator, 0xABCD);
    defer log.deinit();
    try log.record(.{ .time_s = 0.0, .kind = .pointer_down, .x = 10, .y = 20 });
    try log.record(.{ .time_s = 0.016, .kind = .pointer_move, .x = 10, .y = 55 });
    try log.record(.{ .time_s = 0.032, .kind = .pointer_up, .x = 10, .y = 90 });

    const bytes = try log.encode(std.testing.allocator);
    defer std.testing.allocator.free(bytes);
    var decoded = try ReplayLog.decode(std.testing.allocator, bytes);
    defer decoded.deinit();
    try std.testing.expectEqual(@as(u64, 0xABCD), decoded.seed);
    try std.testing.expectEqual(@as(usize, 3), decoded.samples.items.len);
    try std.testing.expectEqual(@as(f64, 90), decoded.samples.items[2].y);
}
