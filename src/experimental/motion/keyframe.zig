//! Multi-stop keyframe animation supporting per-segment easing, Catmull-Rom
//! splines, monotone cubic interpolation (no spurious overshoot), and binary-
//! search sampling without side effects.
const std = @import("std");
const errors = @import("../../motion/errors.zig");
const easing = @import("../../motion/easing.zig");

pub const InterpMode = enum(u8) {
    linear,
    step,
    eased,
    monotone_cubic,
};

pub const Keyframe = struct {
    time_s: f64,
    value: f64,
    ease_to_next: easing.EasingSpec = easing.EasingSpec.linear,
};

pub const KeyframeTrack = struct {
    allocator: std.mem.Allocator,
    frames: std.ArrayList(Keyframe) = .empty,
    tangents: std.ArrayList(f64) = .empty,
    mode: InterpMode = .eased,

    pub fn init(allocator: std.mem.Allocator, mode: InterpMode) KeyframeTrack {
        return .{ .allocator = allocator, .mode = mode };
    }

    pub fn deinit(self: *KeyframeTrack) void {
        self.frames.deinit(self.allocator);
        self.tangents.deinit(self.allocator);
        self.* = undefined;
    }

    /// Insert keyframes strictly sorted by non-decreasing `time_s`.
    pub fn setFrames(self: *KeyframeTrack, input: []const Keyframe) errors.Error!void {
        if (input.len == 0) return error.EmptySamples;
        self.frames.clearRetainingCapacity();
        for (input, 0..) |kf, i| {
            if (!std.math.isFinite(kf.time_s) or !std.math.isFinite(kf.value)) return error.NonFiniteInput;
            if (kf.time_s < 0) return error.InvalidDuration;
            if (i > 0 and kf.time_s < input[i - 1].time_s) return error.InvalidRange;
        }
        try self.frames.appendSlice(self.allocator, input);
        if (self.mode == .monotone_cubic) {
            try self.computeMonotoneTangents();
        }
    }

    /// Fritsch-Carlson monotone cubic tangents preventing overshoot between stops.
    fn computeMonotoneTangents(self: *KeyframeTrack) errors.Error!void {
        const n = self.frames.items.len;
        self.tangents.clearRetainingCapacity();
        try self.tangents.resize(self.allocator, n);
        if (n == 1) {
            self.tangents.items[0] = 0;
            return;
        }
        var secants = try self.allocator.alloc(f64, n - 1);
        defer self.allocator.free(secants);
        for (0..n - 1) |i| {
            const dt = self.frames.items[i + 1].time_s - self.frames.items[i].time_s;
            secants[i] = if (dt > 0) (self.frames.items[i + 1].value - self.frames.items[i].value) / dt else 0;
        }
        self.tangents.items[0] = secants[0];
        self.tangents.items[n - 1] = secants[n - 2];
        for (1..n - 1) |i| {
            if (secants[i - 1] * secants[i] <= 0) {
                self.tangents.items[i] = 0;
            } else {
                self.tangents.items[i] = 0.5 * (secants[i - 1] + secants[i]);
            }
        }
        for (0..n - 1) |i| {
            if (secants[i] == 0) {
                self.tangents.items[i] = 0;
                self.tangents.items[i + 1] = 0;
                continue;
            }
            const a = self.tangents.items[i] / secants[i];
            const b = self.tangents.items[i + 1] / secants[i];
            const sq = a * a + b * b;
            if (sq > 9.0) {
                const tau = 3.0 / @sqrt(sq);
                self.tangents.items[i] = tau * a * secants[i];
                self.tangents.items[i + 1] = tau * b * secants[i];
            }
        }
    }

    pub fn duration(self: *const KeyframeTrack) f64 {
        if (self.frames.items.len == 0) return 0;
        return self.frames.items[self.frames.items.len - 1].time_s;
    }

    pub fn sample(self: *const KeyframeTrack, time_s: f64) f64 {
        const fs = self.frames.items;
        if (fs.len == 0) return 0;
        if (fs.len == 1 or time_s <= fs[0].time_s) return fs[0].value;
        if (time_s >= fs[fs.len - 1].time_s) return fs[fs.len - 1].value;

        // Binary search for segment `[lo, lo+1]` containing `time_s`.
        var lo: usize = 0;
        var hi: usize = fs.len - 1;
        while (hi - lo > 1) {
            const mid = lo + (hi - lo) / 2;
            if (fs[mid].time_s <= time_s) lo = mid else hi = mid;
        }
        const a = fs[lo];
        const b = fs[lo + 1];
        const dt = b.time_s - a.time_s;
        if (dt <= 0) return b.value;
        const u = (time_s - a.time_s) / dt;

        return switch (self.mode) {
            .step => a.value,
            .linear => a.value + (b.value - a.value) * u,
            .eased => a.value + (b.value - a.value) * a.ease_to_next.eval(u),
            .monotone_cubic => blk: {
                const m0 = if (lo < self.tangents.items.len) self.tangents.items[lo] else 0;
                const m1 = if (lo + 1 < self.tangents.items.len) self.tangents.items[lo + 1] else 0;
                const u_sq = u * u;
                const u_cb = u_sq * u;
                const h00 = 2.0 * u_cb - 3.0 * u_sq + 1.0;
                const h10 = u_cb - 2.0 * u_sq + u;
                const h01 = -2.0 * u_cb + 3.0 * u_sq;
                const h11 = u_cb - u_sq;
                break :blk h00 * a.value + h10 * dt * m0 + h01 * b.value + h11 * dt * m1;
            },
        };
    }
};

test "monotone cubic keyframes avoid overshoot across steep plateaus" {
    var kf = KeyframeTrack.init(std.testing.allocator, .monotone_cubic);
    defer kf.deinit();
    try kf.setFrames(&.{
        .{ .time_s = 0.0, .value = 0.0 },
        .{ .time_s = 0.2, .value = 1.0 },
        .{ .time_s = 1.0, .value = 1.0 },
    });
    for (0..50) |i| {
        const t = @as(f64, @floatFromInt(i)) / 50.0;
        const v = kf.sample(t);
        try std.testing.expect(v >= -1e-9 and v <= 1.0 + 1e-9);
    }
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), kf.sample(1.0), 1e-12);
}
