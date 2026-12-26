//! Normalized cubic-Bézier shape morphing with topology alignment (promoting
//! lines/quads to cubics, subdividing to matching segment counts, optional
//! closed-loop cyclic shift minimization, and crossfade fallback signaling).
const std = @import("std");
const errors = @import("../../motion/errors.zig");
const path_motion = @import("../../motion/path_motion.zig");

pub const Vec2 = path_motion.Vec2;

pub const CubicSeg = struct {
    p0: Vec2,
    p1: Vec2,
    p2: Vec2,
    p3: Vec2,

    pub fn fromLine(p0: Vec2, p1: Vec2) CubicSeg {
        return .{
            .p0 = p0,
            .p1 = .{ .x = p0.x + (p1.x - p0.x) / 3.0, .y = p0.y + (p1.y - p0.y) / 3.0 },
            .p2 = .{ .x = p0.x + (p1.x - p0.x) * (2.0 / 3.0), .y = p0.y + (p1.y - p0.y) * (2.0 / 3.0) },
            .p3 = p1,
        };
    }

    pub fn fromQuad(p0: Vec2, p1: Vec2, p2: Vec2) CubicSeg {
        return .{
            .p0 = p0,
            .p1 = .{ .x = p0.x + (2.0 / 3.0) * (p1.x - p0.x), .y = p0.y + (2.0 / 3.0) * (p1.y - p0.y) },
            .p2 = .{ .x = p2.x + (2.0 / 3.0) * (p1.x - p2.x), .y = p2.y + (2.0 / 3.0) * (p1.y - p2.y) },
            .p3 = p2,
        };
    }

    /// De Casteljau subdivision at `t = 0.5`.
    pub fn splitMid(self: CubicSeg) struct { left: CubicSeg, right: CubicSeg } {
        const p01 = mid(self.p0, self.p1);
        const p12 = mid(self.p1, self.p2);
        const p23 = mid(self.p2, self.p3);
        const p012 = mid(p01, p12);
        const p123 = mid(p12, p23);
        const p0123 = mid(p012, p123);
        return .{
            .left = .{ .p0 = self.p0, .p1 = p01, .p2 = p012, .p3 = p0123 },
            .right = .{ .p0 = p0123, .p1 = p123, .p2 = p23, .p3 = self.p3 },
        };
    }

    pub fn lerp(a: CubicSeg, b: CubicSeg, t: f64) CubicSeg {
        return .{
            .p0 = lerpPt(a.p0, b.p0, t),
            .p1 = lerpPt(a.p1, b.p1, t),
            .p2 = lerpPt(a.p2, b.p2, t),
            .p3 = lerpPt(a.p3, b.p3, t),
        };
    }

    fn mid(a: Vec2, b: Vec2) Vec2 {
        return .{ .x = 0.5 * (a.x + b.x), .y = 0.5 * (a.y + b.y) };
    }

    fn lerpPt(a: Vec2, b: Vec2, t: f64) Vec2 {
        return .{ .x = a.x + (b.x - a.x) * t, .y = a.y + (b.y - a.y) * t };
    }
};

pub const MorphShape = struct {
    allocator: std.mem.Allocator,
    from: std.ArrayList(CubicSeg) = .empty,
    to: std.ArrayList(CubicSeg) = .empty,
    needs_crossfade: bool = false,

    pub fn init(allocator: std.mem.Allocator) MorphShape {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *MorphShape) void {
        self.from.deinit(self.allocator);
        self.to.deinit(self.allocator);
        self.* = undefined;
    }

    /// Normalize two cubic chains to identical segment counts and align cyclic
    /// shift when `closed` is true to prevent twisted morph paths.
    pub fn prepare(
        self: *MorphShape,
        src: []const CubicSeg,
        dst: []const CubicSeg,
        closed: bool,
    ) errors.Error!void {
        self.from.clearRetainingCapacity();
        self.to.clearRetainingCapacity();
        self.needs_crossfade = false;
        if (src.len == 0 or dst.len == 0) {
            self.needs_crossfade = true;
            return;
        }
        try self.from.appendSlice(self.allocator, src);
        try self.to.appendSlice(self.allocator, dst);

        // Subdivide the shorter list until segment counts match cleanly.
        while (self.from.items.len < self.to.items.len) {
            try subdivideLongest(&self.from, self.allocator);
        }
        while (self.to.items.len < self.from.items.len) {
            try subdivideLongest(&self.to, self.allocator);
        }

        if (closed and self.to.items.len > 1) {
            var best_shift: usize = 0;
            var best_cost = std.math.inf(f64);
            const n = self.to.items.len;
            for (0..n) |shift| {
                var cost: f64 = 0;
                for (0..n) |i| {
                    const a = self.from.items[i].p0;
                    const b = self.to.items[(i + shift) % n].p0;
                    const dx = a.x - b.x;
                    const dy = a.y - b.y;
                    cost += dx * dx + dy * dy;
                }
                if (cost < best_cost) {
                    best_cost = cost;
                    best_shift = shift;
                }
            }
            if (best_shift != 0) {
                std.mem.rotate(CubicSeg, self.to.items, best_shift);
            }
        }
    }

    fn subdivideLongest(list: *std.ArrayList(CubicSeg), allocator: std.mem.Allocator) !void {
        var best_idx: usize = 0;
        var best_len: f64 = -1;
        for (list.items, 0..) |seg, i| {
            const d = Vec2.sub(seg.p3, seg.p0).len();
            if (d > best_len) {
                best_len = d;
                best_idx = i;
            }
        }
        const split = list.items[best_idx].splitMid();
        list.items[best_idx] = split.left;
        try list.insert(allocator, best_idx + 1, split.right);
    }

    pub fn sample(self: *const MorphShape, t: f64, out: []CubicSeg) usize {
        const u = std.math.clamp(t, 0.0, 1.0);
        const n = @min(out.len, @min(self.from.items.len, self.to.items.len));
        for (0..n) |i| {
            out[i] = CubicSeg.lerp(self.from.items[i], self.to.items[i], u);
        }
        return n;
    }
};

test "morph shape promotes polygons, aligns closed rotation shift, and interpolates smoothly" {
    var ms = MorphShape.init(std.testing.allocator);
    defer ms.deinit();

    // Triangle (3 segments) -> rotated Square (4 segments)
    const tri = [_]CubicSeg{
        CubicSeg.fromLine(.{ .x = 0, .y = 0 }, .{ .x = 100, .y = 0 }),
        CubicSeg.fromLine(.{ .x = 100, .y = 0 }, .{ .x = 50, .y = 100 }),
        CubicSeg.fromLine(.{ .x = 50, .y = 100 }, .{ .x = 0, .y = 0 }),
    };
    const sq = [_]CubicSeg{
        CubicSeg.fromLine(.{ .x = 100, .y = 100 }, .{ .x = 0, .y = 100 }),
        CubicSeg.fromLine(.{ .x = 0, .y = 100 }, .{ .x = 0, .y = 0 }),
        CubicSeg.fromLine(.{ .x = 0, .y = 0 }, .{ .x = 100, .y = 0 }),
        CubicSeg.fromLine(.{ .x = 100, .y = 0 }, .{ .x = 100, .y = 100 }),
    };
    try ms.prepare(&tri, &sq, true);
    try std.testing.expectEqual(@as(usize, 4), ms.from.items.len);
    // Closed alignment rotates `sq` so vertex 0 matches (0, 0) instead of (100, 100).
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), ms.to.items[0].p0.x, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), ms.to.items[0].p0.y, 1e-9);

    var out: [4]CubicSeg = undefined;
    try std.testing.expectEqual(@as(usize, 4), ms.sample(0.5, &out));
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), out[0].p0.x, 1e-9);
}
