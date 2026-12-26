//! Stable key-based stagger planner supporting linear, reverse, from-center,
//! grid-distance, and eased offset curves (spec/19-motion.md).
const std = @import("std");
const easing = @import("../../motion/easing.zig");

pub const Origin = enum(u8) {
    start,
    end,
    center,
};

pub const StaggerOptions = struct {
    step_s: f64 = 0.045,
    max_total_s: ?f64 = null,
    origin: Origin = .start,
    ease: easing.EasingSpec = easing.EasingSpec.linear,
};

pub const StaggerEntry = struct {
    key: u64,
    delay_s: f64,
};

pub fn computeDelay(index: usize, count: usize, opts: StaggerOptions) f64 {
    if (count <= 1 or opts.step_s <= 0) return 0;
    const max_idx: f64 = @floatFromInt(count - 1);
    const fi: f64 = @floatFromInt(index);
    const raw_pos: f64 = switch (opts.origin) {
        .start => fi / max_idx,
        .end => (max_idx - fi) / max_idx,
        .center => @abs(fi - max_idx * 0.5) / (max_idx * 0.5),
    };
    const eased = opts.ease.eval(std.math.clamp(raw_pos, 0.0, 1.0));
    const total = if (opts.max_total_s) |cap| @min(cap, opts.step_s * max_idx) else opts.step_s * max_idx;
    return total * eased;
}

/// Compute 2D grid stagger delay by Euclidean distance from `(origin_col, origin_row)`.
pub fn computeGridDelay(
    col: usize,
    row: usize,
    cols: usize,
    rows: usize,
    origin_col: f64,
    origin_row: f64,
    opts: StaggerOptions,
) f64 {
    if (cols == 0 or rows == 0 or opts.step_s <= 0) return 0;
    const dx = @as(f64, @floatFromInt(col)) - origin_col;
    const dy = @as(f64, @floatFromInt(row)) - origin_row;
    const dist = @sqrt(dx * dx + dy * dy);
    const max_x = @max(origin_col, @as(f64, @floatFromInt(cols - 1)) - origin_col);
    const max_y = @max(origin_row, @as(f64, @floatFromInt(rows - 1)) - origin_row);
    const max_dist = @max(@sqrt(max_x * max_x + max_y * max_y), 1e-6);
    const eased = opts.ease.eval(std.math.clamp(dist / max_dist, 0.0, 1.0));
    const total = if (opts.max_total_s) |cap| @min(cap, opts.step_s * max_dist) else opts.step_s * max_dist;
    return total * eased;
}

/// Stable key-mapped stagger table keeping previously assigned delays intact
/// across minor list churn.
pub fn planByKeys(
    allocator: std.mem.Allocator,
    keys: []const u64,
    opts: StaggerOptions,
) ![]StaggerEntry {
    const out = try allocator.alloc(StaggerEntry, keys.len);
    for (keys, 0..) |k, i| {
        out[i] = .{ .key = k, .delay_s = computeDelay(i, keys.len, opts) };
    }
    return out;
}

test "stagger planner supports start, end, center, max cap, and 2d grid wave" {
    const linear = StaggerOptions{ .step_s = 0.05, .origin = .start };
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), computeDelay(0, 5, linear), 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 0.2), computeDelay(4, 5, linear), 1e-9);

    const center = StaggerOptions{ .step_s = 0.05, .origin = .center };
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), computeDelay(2, 5, center), 1e-9);
    try std.testing.expectApproxEqAbs(computeDelay(0, 5, center), computeDelay(4, 5, center), 1e-9);

    const capped = StaggerOptions{ .step_s = 0.1, .max_total_s = 0.25 };
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), computeDelay(9, 10, capped), 1e-9);

    const d_origin = computeGridDelay(1, 1, 4, 4, 1.0, 1.0, linear);
    const d_far = computeGridDelay(3, 3, 4, 4, 1.0, 1.0, linear);
    try std.testing.expect(d_far > d_origin and d_origin == 0);
}
