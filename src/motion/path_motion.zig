//! Arc-length parameterized 2D motion paths (lines, quadratic & cubic Bézier
//! chains) providing constant-speed travel, tangent heading, normal vector,
//! and LUT inversion for path-following UI elements and indicators.
const std = @import("std");
const errors = @import("errors.zig");

pub const Vec2 = struct {
    x: f64,
    y: f64,

    pub fn add(a: Vec2, b: Vec2) Vec2 {
        return .{ .x = a.x + b.x, .y = a.y + b.y };
    }
    pub fn sub(a: Vec2, b: Vec2) Vec2 {
        return .{ .x = a.x - b.x, .y = a.y - b.y };
    }
    pub fn scale(a: Vec2, s: f64) Vec2 {
        return .{ .x = a.x * s, .y = a.y * s };
    }
    pub fn len(a: Vec2) f64 {
        return @sqrt(a.x * a.x + a.y * a.y);
    }
    pub fn normalize(a: Vec2) Vec2 {
        const l = a.len();
        if (l <= 1e-12) return .{ .x = 1, .y = 0 };
        return .{ .x = a.x / l, .y = a.y / l };
    }
};

pub const PathSample = struct {
    position: Vec2,
    tangent: Vec2,
    normal: Vec2,
    angle_rad: f64,
};

pub const Segment = union(enum) {
    line: struct { p0: Vec2, p1: Vec2 },
    quad: struct { p0: Vec2, p1: Vec2, p2: Vec2 },
    cubic: struct { p0: Vec2, p1: Vec2, p2: Vec2, p3: Vec2 },

    pub fn eval(self: Segment, t: f64) Vec2 {
        const u = std.math.clamp(t, 0.0, 1.0);
        const v = 1.0 - u;
        return switch (self) {
            .line => |s| .{
                .x = s.p0.x + (s.p1.x - s.p0.x) * u,
                .y = s.p0.y + (s.p1.y - s.p0.y) * u,
            },
            .quad => |s| .{
                .x = v * v * s.p0.x + 2.0 * v * u * s.p1.x + u * u * s.p2.x,
                .y = v * v * s.p0.y + 2.0 * v * u * s.p1.y + u * u * s.p2.y,
            },
            .cubic => |s| .{
                .x = v * v * v * s.p0.x + 3.0 * v * v * u * s.p1.x + 3.0 * v * u * u * s.p2.x + u * u * u * s.p3.x,
                .y = v * v * v * s.p0.y + 3.0 * v * v * u * s.p1.y + 3.0 * v * u * u * s.p2.y + u * u * u * s.p3.y,
            },
        };
    }

    pub fn derivative(self: Segment, t: f64) Vec2 {
        const u = std.math.clamp(t, 0.0, 1.0);
        const v = 1.0 - u;
        return switch (self) {
            .line => |s| Vec2.sub(s.p1, s.p0),
            .quad => |s| .{
                .x = 2.0 * v * (s.p1.x - s.p0.x) + 2.0 * u * (s.p2.x - s.p1.x),
                .y = 2.0 * v * (s.p1.y - s.p0.y) + 2.0 * u * (s.p2.y - s.p1.y),
            },
            .cubic => |s| .{
                .x = 3.0 * v * v * (s.p1.x - s.p0.x) + 6.0 * v * u * (s.p2.x - s.p1.x) + 3.0 * u * u * (s.p3.x - s.p2.x),
                .y = 3.0 * v * v * (s.p1.y - s.p0.y) + 6.0 * v * u * (s.p2.y - s.p1.y) + 3.0 * u * u * (s.p3.y - s.p2.y),
            },
        };
    }
};

const LutEntry = struct {
    seg_idx: u32,
    t: f64,
    s: f64, // cumulative arc length
};

pub const MotionPath = struct {
    allocator: std.mem.Allocator,
    segments: std.ArrayList(Segment) = .empty,
    lut: std.ArrayList(LutEntry) = .empty,
    total_length: f64 = 0,
    samples_per_segment: usize = 32,

    pub fn init(allocator: std.mem.Allocator) MotionPath {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *MotionPath) void {
        self.segments.deinit(self.allocator);
        self.lut.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn addSegment(self: *MotionPath, seg: Segment) !void {
        try self.segments.append(self.allocator, seg);
    }

    /// Build cumulative arc-length lookup table for constant-speed sampling.
    pub fn buildLut(self: *MotionPath) errors.Error!void {
        if (self.segments.items.len == 0) return error.EmptySamples;
        self.lut.clearRetainingCapacity();
        self.total_length = 0;

        const n_sub = @max(self.samples_per_segment, 4);
        var prev = self.segments.items[0].eval(0);
        try self.lut.append(self.allocator, .{ .seg_idx = 0, .t = 0, .s = 0 });

        for (self.segments.items, 0..) |seg, si| {
            for (1..n_sub + 1) |k| {
                const t = @as(f64, @floatFromInt(k)) / @as(f64, @floatFromInt(n_sub));
                const pt = seg.eval(t);
                const d = Vec2.sub(pt, prev).len();
                self.total_length += d;
                try self.lut.append(self.allocator, .{
                    .seg_idx = @intCast(si),
                    .t = t,
                    .s = self.total_length,
                });
                prev = pt;
            }
        }
    }

    /// Sample at normalized arc-length fraction `u in [0, 1]` for constant speed.
    pub fn sampleProgress(self: *const MotionPath, u: f64) PathSample {
        return self.sampleDistance(std.math.clamp(u, 0.0, 1.0) * self.total_length);
    }

    /// Sample at exact distance `dist` along the path.
    pub fn sampleDistance(self: *const MotionPath, dist: f64) PathSample {
        if (self.segments.items.len == 0 or self.lut.items.len == 0) {
            return .{
                .position = .{ .x = 0, .y = 0 },
                .tangent = .{ .x = 1, .y = 0 },
                .normal = .{ .x = 0, .y = 1 },
                .angle_rad = 0,
            };
        }
        const s = std.math.clamp(dist, 0.0, self.total_length);
        var lo: usize = 0;
        var hi: usize = self.lut.items.len - 1;
        while (hi - lo > 1) {
            const mid = lo + (hi - lo) / 2;
            if (self.lut.items[mid].s <= s) lo = mid else hi = mid;
        }
        const a = self.lut.items[lo];
        const b = self.lut.items[hi];
        const seg_idx = b.seg_idx;
        const t0: f64 = if (a.seg_idx == seg_idx) a.t else 0.0;
        const span = b.s - a.s;
        const frac = if (span > 1e-12) (s - a.s) / span else 0.0;
        const t = t0 + (b.t - t0) * frac;

        const seg = self.segments.items[seg_idx];
        const pos = seg.eval(t);
        const tan = seg.derivative(t).normalize();
        return .{
            .position = pos,
            .tangent = tan,
            .normal = .{ .x = -tan.y, .y = tan.x },
            .angle_rad = std.math.atan2(tan.y, tan.x),
        };
    }

    /// Sample the full bounding box of the path using LUT points.
    pub fn bounds(self: *const MotionPath) struct { min_x: f64, min_y: f64, max_x: f64, max_y: f64 } {
        var min_x = std.math.inf(f64);
        var min_y = std.math.inf(f64);
        var max_x = -std.math.inf(f64);
        var max_y = -std.math.inf(f64);
        for (self.lut.items) |entry| {
            const p = self.segments.items[entry.seg_idx].eval(entry.t);
            min_x = @min(min_x, p.x);
            min_y = @min(min_y, p.y);
            max_x = @max(max_x, p.x);
            max_y = @max(max_y, p.y);
        }
        if (self.lut.items.len == 0) return .{ .min_x = 0, .min_y = 0, .max_x = 0, .max_y = 0 };
        return .{ .min_x = min_x, .min_y = min_y, .max_x = max_x, .max_y = max_y };
    }
};

test "motion path maintains constant arc-length speed across non-uniform bezier segments" {
    var path = MotionPath.init(std.testing.allocator);
    defer path.deinit();
    // Heavily skewed cubic control points would bunch up under naive t-sampling.
    try path.addSegment(.{ .cubic = .{
        .p0 = .{ .x = 0, .y = 0 },
        .p1 = .{ .x = 90, .y = 0 },
        .p2 = .{ .x = 95, .y = 0 },
        .p3 = .{ .x = 100, .y = 0 },
    } });
    try path.addSegment(.{ .line = .{
        .p0 = .{ .x = 100, .y = 0 },
        .p1 = .{ .x = 100, .y = 100 },
    } });
    try path.buildLut();
    try std.testing.expectApproxEqAbs(@as(f64, 200.0), path.total_length, 1e-2);

    const p25 = path.sampleProgress(0.25);
    const p50 = path.sampleProgress(0.50);
    const p75 = path.sampleProgress(0.75);
    try std.testing.expectApproxEqAbs(@as(f64, 50.0), p25.position.x, 0.5);
    try std.testing.expectApproxEqAbs(@as(f64, 100.0), p50.position.x, 0.5);
    try std.testing.expectApproxEqAbs(@as(f64, 50.0), p75.position.y, 0.5);
    try std.testing.expectApproxEqAbs(std.math.pi * 0.5, p75.angle_rad, 1e-6);
}
