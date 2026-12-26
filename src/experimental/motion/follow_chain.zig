//! Coupled leader-follower spring chain (cursor trails, elastic ribbons,
//! stacked cards trailing a drag gesture) with per-node stiffness falloff,
//! zero-wake idle detection, and NaN isolation.
const std = @import("std");
const errors = @import("../../motion/errors.zig");
const tolerances = @import("../../motion/tolerances.zig");
const spring_params = @import("../../motion/spring_params.zig");
const spring_solver = @import("../../motion/spring_solver.zig");

pub const FollowNode = struct {
    x: spring_solver.AnalyticSpring,
    y: spring_solver.AnalyticSpring,
};

pub const FollowChain = struct {
    allocator: std.mem.Allocator,
    nodes: std.ArrayList(FollowNode) = .empty,
    leader_x: f64 = 0,
    leader_y: f64 = 0,

    pub fn init(
        allocator: std.mem.Allocator,
        count: usize,
        initial_x: f64,
        initial_y: f64,
        base_params: spring_params.SpringParams,
        stiffness_falloff: f64,
    ) errors.Error!FollowChain {
        if (count == 0) return error.InvalidRange;
        try base_params.validate();
        const fall = std.math.clamp(stiffness_falloff, 0.25, 1.0);
        var chain: FollowChain = .{
            .allocator = allocator,
            .leader_x = initial_x,
            .leader_y = initial_y,
        };
        errdefer chain.deinit();
        var k = base_params.stiffness;
        var c = base_params.damping;
        for (0..count) |_| {
            const p = try spring_params.SpringParams.physical(base_params.mass, k, c);
            try chain.nodes.append(allocator, .{
                .x = try spring_solver.AnalyticSpring.init(initial_x, initial_x, p, tolerances.Tolerance.pixels),
                .y = try spring_solver.AnalyticSpring.init(initial_y, initial_y, p, tolerances.Tolerance.pixels),
            });
            k = @max(10.0, k * fall);
            c = @max(1.0, c * @sqrt(fall));
        }
        return chain;
    }

    pub fn deinit(self: *FollowChain) void {
        self.nodes.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn setLeader(self: *FollowChain, x: f64, y: f64) void {
        if (!std.math.isFinite(x) or !std.math.isFinite(y)) return;
        self.leader_x = x;
        self.leader_y = y;
    }

    pub fn snapAll(self: *FollowChain, x: f64, y: f64) void {
        self.leader_x = x;
        self.leader_y = y;
        for (self.nodes.items) |*n| {
            n.x.target = x;
            n.y.target = y;
            n.x.snapToTarget();
            n.y.snapToTarget();
        }
    }

    pub fn advanceDt(self: *FollowChain, dt_s: f64) errors.Error!bool {
        var any_active = false;
        var prev_x = self.leader_x;
        var prev_y = self.leader_y;
        for (self.nodes.items) |*n| {
            try n.x.retarget(prev_x, null);
            try n.y.retarget(prev_y, null);
            const sx = try n.x.advanceDt(dt_s);
            const sy = try n.y.advanceDt(dt_s);
            if (!sx.settled or !sy.settled) any_active = true;
            prev_x = sx.position;
            prev_y = sy.position;
        }
        return any_active;
    }
};

test "follow chain lags monotonically behind leader and settles to zero wakes" {
    const p = try spring_params.SpringParams.physical(1.0, 400.0, 32.0);
    var chain = try FollowChain.init(std.testing.allocator, 4, 0, 0, p, 0.8);
    defer chain.deinit();

    chain.setLeader(200, 100);
    _ = try chain.advanceDt(0.05);
    for (1..chain.nodes.items.len) |i| {
        try std.testing.expect(chain.nodes.items[i].x.position <= chain.nodes.items[i - 1].x.position + 1e-6);
    }
    var steps: usize = 0;
    while (try chain.advanceDt(1.0 / 60.0)) : (steps += 1) {
        if (steps > 400) break;
    }
    try std.testing.expectApproxEqAbs(@as(f64, 200.0), chain.nodes.items[3].x.position, 0.1);
}
