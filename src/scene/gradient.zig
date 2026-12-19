//! Linear, radial, and conic gradients with ascending stop normalization,
//! deterministic hard edges at repeated positions, and linear-premultiplied
//! interpolation (spec/15-rendering.md).
const std = @import("std");
const color_space = @import("color_space.zig");

pub const Stop = struct {
    position: f32, // [0, 1]
    color: color_space.LinearPremul,
};

pub const GradientKind = union(enum) {
    linear: struct { x0: f32, y0: f32, x1: f32, y1: f32 },
    radial: struct { cx: f32, cy: f32, radius: f32 },
    conic: struct { cx: f32, cy: f32, start_angle_rad: f32 = 0 },
};

pub const Gradient = struct {
    allocator: std.mem.Allocator,
    kind: GradientKind,
    stops: std.ArrayList(Stop) = .empty,

    pub fn init(allocator: std.mem.Allocator, kind: GradientKind) Gradient {
        return .{ .allocator = allocator, .kind = kind };
    }

    pub fn deinit(self: *Gradient) void {
        self.stops.deinit(self.allocator);
        self.* = undefined;
    }

    /// Append stops and keep them deterministically sorted by ascending offset
    /// while preserving original order for repeated offsets (hard edges).
    pub fn setStops(self: *Gradient, raw: []const Stop) !void {
        self.stops.clearRetainingCapacity();
        for (raw) |s| {
            try self.stops.append(self.allocator, .{
                .position = std.math.clamp(s.position, 0.0, 1.0),
                .color = s.color,
            });
        }
        // Stable insertion sort keeps repeated stop positions in authored order.
        var i: usize = 1;
        while (i < self.stops.items.len) : (i += 1) {
            const key = self.stops.items[i];
            var j = i;
            while (j > 0 and self.stops.items[j - 1].position > key.position) : (j -= 1) {
                self.stops.items[j] = self.stops.items[j - 1];
            }
            self.stops.items[j] = key;
        }
    }

    pub fn sampleT(self: *const Gradient, raw_t: f32) color_space.LinearPremul {
        const ss = self.stops.items;
        if (ss.len == 0) return color_space.LinearPremul.transparent;
        const t = std.math.clamp(raw_t, 0.0, 1.0);
        if (t <= ss[0].position) return ss[0].color;
        if (t >= ss[ss.len - 1].position) return ss[ss.len - 1].color;

        var i: usize = 0;
        while (i + 1 < ss.len) : (i += 1) {
            const a = ss[i];
            const b = ss[i + 1];
            if (t >= a.position and t <= b.position) {
                const span = b.position - a.position;
                if (span <= 1e-6) {
                    // Repeated position -> deterministic hard edge.
                    return if (t <= a.position) a.color else b.color;
                }
                const u = (t - a.position) / span;
                return .{
                    .r = a.color.r + (b.color.r - a.color.r) * u,
                    .g = a.color.g + (b.color.g - a.color.g) * u,
                    .b = a.color.b + (b.color.b - a.color.b) * u,
                    .a = a.color.a + (b.color.a - a.color.a) * u,
                };
            }
        }
        return ss[ss.len - 1].color;
    }

    pub fn samplePoint(self: *const Gradient, x: f32, y: f32) color_space.LinearPremul {
        const t: f32 = switch (self.kind) {
            .linear => |l| blk: {
                const dx = l.x1 - l.x0;
                const dy = l.y1 - l.y0;
                const len_sq = dx * dx + dy * dy;
                if (len_sq <= 1e-8) break :blk 0;
                break :blk ((x - l.x0) * dx + (y - l.y0) * dy) / len_sq;
            },
            .radial => |r| blk: {
                if (r.radius <= 1e-6) break :blk 1;
                break :blk @sqrt((x - r.cx) * (x - r.cx) + (y - r.cy) * (y - r.cy)) / r.radius;
            },
            .conic => |c| blk: {
                const ang = std.math.atan2(y - c.cy, x - c.cx) - c.start_angle_rad;
                break :blk @mod(ang, std.math.tau) / std.math.tau;
            },
        };
        return self.sampleT(t);
    }
};

test "gradient sorts stops stably, handles hard edges, and interpolates premultiplied linear" {
    var g = Gradient.init(std.testing.allocator, .{ .linear = .{ .x0 = 0, .y0 = 0, .x1 = 100, .y1 = 0 } });
    defer g.deinit();
    try g.setStops(&.{
        .{ .position = 1.0, .color = color_space.LinearPremul.white_opaque },
        .{ .position = 0.0, .color = color_space.LinearPremul.black_opaque },
        .{ .position = 0.5, .color = color_space.LinearPremul.fromLinearStraight(1, 0, 0, 1) },
        .{ .position = 0.5, .color = color_space.LinearPremul.fromLinearStraight(0, 0, 1, 1) },
    });
    const left = g.samplePoint(49, 0);
    const right = g.samplePoint(51, 0);
    try std.testing.expect(left.r > 0.9 and left.b < 0.05);
    try std.testing.expect(right.b > 0.01 and right.r < 0.05);
}
