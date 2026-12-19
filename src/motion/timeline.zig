//! Timeline DAG implementing spec/19-motion.md and spec/47-motion-api.md:
//! - Nodes start on absolute offset (`at`), predecessor start (`after_start`),
//!   or predecessor completion (`after_finish`).
//! - Cycle detection rejects circular dependencies before execution.
//! - Unbounded (infinite) predecessors are rejected for `after_finish`.
//! - Delayed events capture owner generation and sequence `attempt` so restart
//!   invalidates stale events cleanly.
//! - Boundary events fire exactly once per crossed threshold in traversal order.
//! - `skip()` advances logical completion once even if no frame rendered.
//! - `seek()` defaults to side-effect-free evaluation.
const std = @import("std");
const errors = @import("errors.zig");

pub const NodeIndex = u32;

pub const StartCondition = union(enum) {
    absolute: f64,
    after_start: struct { node: NodeIndex, offset_s: f64 = 0 },
    after_finish: struct { node: NodeIndex, offset_s: f64 = 0 },
};

pub const NodePhase = enum(u8) {
    pending,
    running,
    finished,
    cancelled,
};

pub const TimelineNode = struct {
    id: NodeIndex,
    label_tag: u64 = 0,
    condition: StartCondition,
    duration_s: f64,
    unbounded: bool = false,
    phase: NodePhase = .pending,
    started_at_s: ?f64 = null,
    finished_at_s: ?f64 = null,
    elapsed_s: f64 = 0,
    start_emitted: bool = false,
    finish_emitted: bool = false,
};

pub const EventKind = enum(u8) {
    node_started,
    node_finished,
    marker_crossed,
    timeline_finished,
};

pub const TimelineEvent = struct {
    kind: EventKind,
    node_id: NodeIndex = 0,
    label_tag: u64 = 0,
    attempt: u64,
    owner_generation: u32,
    at_time_s: f64,
};

pub const Marker = struct {
    label_tag: u64,
    time_s: f64,
    fired: bool = false,
};

pub const Timeline = struct {
    allocator: std.mem.Allocator,
    nodes: std.ArrayList(TimelineNode) = .empty,
    markers: std.ArrayList(Marker) = .empty,
    events: std.ArrayList(TimelineEvent) = .empty,
    elapsed_s: f64 = 0,
    owner_generation: u32 = 1,
    attempt: u64 = 1,
    paused: bool = false,
    finished: bool = false,
    finish_emitted: bool = false,
    stale_events_dropped: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, owner_generation: u32) Timeline {
        return .{ .allocator = allocator, .owner_generation = owner_generation };
    }

    pub fn deinit(self: *Timeline) void {
        self.nodes.deinit(self.allocator);
        self.markers.deinit(self.allocator);
        self.events.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn addNode(
        self: *Timeline,
        label_tag: u64,
        condition: StartCondition,
        duration_s: f64,
        unbounded: bool,
    ) errors.Error!NodeIndex {
        if (!std.math.isFinite(duration_s) or duration_s < 0) return error.InvalidDuration;
        switch (condition) {
            .absolute => |t| if (!std.math.isFinite(t) or t < 0) return error.InvalidDuration,
            .after_start => |dep| {
                if (dep.node >= self.nodes.items.len) return error.NodeNotFound;
                if (!std.math.isFinite(dep.offset_s) or dep.offset_s < 0) return error.InvalidDuration;
            },
            .after_finish => |dep| {
                if (dep.node >= self.nodes.items.len) return error.NodeNotFound;
                if (!std.math.isFinite(dep.offset_s) or dep.offset_s < 0) return error.InvalidDuration;
                if (self.nodes.items[dep.node].unbounded) return error.UnboundedPredecessor;
            },
        }
        const id: NodeIndex = @intCast(self.nodes.items.len);
        try self.nodes.append(self.allocator, .{
            .id = id,
            .label_tag = label_tag,
            .condition = condition,
            .duration_s = duration_s,
            .unbounded = unbounded,
        });
        return id;
    }

    /// Replace an existing node's dependency (for DAG validation & dynamic linking).
    pub fn setCondition(self: *Timeline, node: NodeIndex, condition: StartCondition) errors.Error!void {
        if (node >= self.nodes.items.len) return error.NodeNotFound;
        if (condition == .after_finish) {
            const dep = condition.after_finish.node;
            if (dep >= self.nodes.items.len) return error.NodeNotFound;
            if (self.nodes.items[dep].unbounded) return error.UnboundedPredecessor;
        }
        const prev = self.nodes.items[node].condition;
        self.nodes.items[node].condition = condition;
        self.validateDag() catch |err| {
            self.nodes.items[node].condition = prev;
            return err;
        };
    }

    pub fn addMarker(self: *Timeline, label_tag: u64, time_s: f64) errors.Error!void {
        if (!std.math.isFinite(time_s) or time_s < 0) return error.InvalidDuration;
        try self.markers.append(self.allocator, .{ .label_tag = label_tag, .time_s = time_s });
    }

    /// Detect dependency cycles using 3-color iterative/bounded DFS.
    pub fn validateDag(self: *const Timeline) errors.Error!void {
        const n = self.nodes.items.len;
        if (n == 0) return;
        const colors = try self.allocator.alloc(u8, n); // 0=white, 1=gray, 2=black
        defer self.allocator.free(colors);
        @memset(colors, 0);

        for (0..n) |start| {
            if (colors[start] != 0) continue;
            var curr: ?usize = start;
            while (curr) |idx| {
                if (colors[idx] == 1) return error.CycleDetected;
                if (colors[idx] == 2) break;
                colors[idx] = 1;
                const dep: ?NodeIndex = switch (self.nodes.items[idx].condition) {
                    .absolute => null,
                    .after_start => |d| d.node,
                    .after_finish => |d| d.node,
                };
                if (dep) |d| {
                    if (d >= n) return error.NodeNotFound;
                    if (colors[d] == 1) return error.CycleDetected;
                    if (colors[d] == 0) {
                        curr = d;
                        continue;
                    }
                }
                break;
            }
            // Mark chain black.
            var mark_idx: ?usize = start;
            while (mark_idx) |idx| {
                if (colors[idx] != 1) break;
                colors[idx] = 2;
                mark_idx = switch (self.nodes.items[idx].condition) {
                    .absolute => null,
                    .after_start => |d| d.node,
                    .after_finish => |d| d.node,
                };
            }
        }
    }

    /// Complete a running node early (e.g. when an analytic spring settles ahead of estimate).
    pub fn completeNodeEarly(self: *Timeline, node: NodeIndex) !void {
        if (node >= self.nodes.items.len) return error.NodeNotFound;
        const n = &self.nodes.items[node];
        if (n.phase == .finished) return;
        n.phase = .finished;
        n.finished_at_s = self.elapsed_s;
        if (!n.finish_emitted) {
            n.finish_emitted = true;
            try self.events.append(self.allocator, .{
                .kind = .node_finished,
                .node_id = n.id,
                .label_tag = n.label_tag,
                .attempt = self.attempt,
                .owner_generation = self.owner_generation,
                .at_time_s = self.elapsed_s,
            });
        }
        try self.cascade(false);
    }

    /// Advance local active time and fire crossed events in traversal order.
    pub fn advanceDt(self: *Timeline, dt_s: f64) errors.Error!void {
        if (self.paused or self.finished or !std.math.isFinite(dt_s) or dt_s < 0) return;
        self.elapsed_s += dt_s;
        try self.cascade(true);
    }

    fn cascade(self: *Timeline, emit_markers: bool) errors.Error!void {
        // Iterate until zero-duration nodes stop cascading.
        var progress = true;
        var passes: usize = 0;
        while (progress and passes <= self.nodes.items.len + 2) : (passes += 1) {
            progress = false;
            for (self.nodes.items) |*n| {
                if (n.phase == .pending) {
                    const start_time = self.readyStartTime(n.condition) orelse continue;
                    if (self.elapsed_s + 1e-12 >= start_time) {
                        n.phase = .running;
                        n.started_at_s = start_time;
                        n.elapsed_s = @max(0.0, self.elapsed_s - start_time);
                        progress = true;
                        if (!n.start_emitted) {
                            n.start_emitted = true;
                            try self.events.append(self.allocator, .{
                                .kind = .node_started,
                                .node_id = n.id,
                                .label_tag = n.label_tag,
                                .attempt = self.attempt,
                                .owner_generation = self.owner_generation,
                                .at_time_s = start_time,
                            });
                        }
                    }
                }
                if (n.phase == .running) {
                    const start_t = n.started_at_s orelse self.elapsed_s;
                    n.elapsed_s = @max(0.0, self.elapsed_s - start_t);
                    if (!n.unbounded and n.elapsed_s + 1e-12 >= n.duration_s) {
                        n.phase = .finished;
                        n.finished_at_s = start_t + n.duration_s;
                        progress = true;
                        if (!n.finish_emitted) {
                            n.finish_emitted = true;
                            try self.events.append(self.allocator, .{
                                .kind = .node_finished,
                                .node_id = n.id,
                                .label_tag = n.label_tag,
                                .attempt = self.attempt,
                                .owner_generation = self.owner_generation,
                                .at_time_s = n.finished_at_s.?,
                            });
                        }
                    }
                }
            }
        }

        if (emit_markers) {
            for (self.markers.items) |*m| {
                if (!m.fired and self.elapsed_s + 1e-12 >= m.time_s) {
                    m.fired = true;
                    try self.events.append(self.allocator, .{
                        .kind = .marker_crossed,
                        .label_tag = m.label_tag,
                        .attempt = self.attempt,
                        .owner_generation = self.owner_generation,
                        .at_time_s = m.time_s,
                    });
                }
            }
        }

        if (!self.finished and self.allBoundedFinished()) {
            self.finished = true;
            if (!self.finish_emitted) {
                self.finish_emitted = true;
                try self.events.append(self.allocator, .{
                    .kind = .timeline_finished,
                    .attempt = self.attempt,
                    .owner_generation = self.owner_generation,
                    .at_time_s = self.elapsed_s,
                });
            }
        }
    }

    fn readyStartTime(self: *const Timeline, cond: StartCondition) ?f64 {
        return switch (cond) {
            .absolute => |t| t,
            .after_start => |d| if (self.nodes.items[d.node].started_at_s) |st| st + d.offset_s else null,
            .after_finish => |d| if (self.nodes.items[d.node].finished_at_s) |ft| ft + d.offset_s else null,
        };
    }

    fn allBoundedFinished(self: *const Timeline) bool {
        if (self.nodes.items.len == 0) return true;
        for (self.nodes.items) |n| {
            if (!n.unbounded and n.phase != .finished) return false;
        }
        return true;
    }

    /// Idempotent skip: advances all bounded nodes and completion event once,
    /// even if zero frames were ever rendered.
    pub fn skip(self: *Timeline) errors.Error!void {
        if (self.finished) return;
        for (self.nodes.items) |*n| {
            if (n.unbounded) continue;
            if (!n.start_emitted) {
                n.start_emitted = true;
                n.started_at_s = self.elapsed_s;
                try self.events.append(self.allocator, .{
                    .kind = .node_started,
                    .node_id = n.id,
                    .label_tag = n.label_tag,
                    .attempt = self.attempt,
                    .owner_generation = self.owner_generation,
                    .at_time_s = self.elapsed_s,
                });
            }
            n.phase = .finished;
            n.finished_at_s = self.elapsed_s;
            if (!n.finish_emitted) {
                n.finish_emitted = true;
                try self.events.append(self.allocator, .{
                    .kind = .node_finished,
                    .node_id = n.id,
                    .label_tag = n.label_tag,
                    .attempt = self.attempt,
                    .owner_generation = self.owner_generation,
                    .at_time_s = self.elapsed_s,
                });
            }
        }
        self.finished = true;
        if (!self.finish_emitted) {
            self.finish_emitted = true;
            try self.events.append(self.allocator, .{
                .kind = .timeline_finished,
                .attempt = self.attempt,
                .owner_generation = self.owner_generation,
                .at_time_s = self.elapsed_s,
            });
        }
    }

    /// Restart timeline, incrementing `attempt` so stale delayed events are ignored.
    pub fn restart(self: *Timeline) void {
        self.attempt += 1;
        self.elapsed_s = 0;
        self.finished = false;
        self.finish_emitted = false;
        self.paused = false;
        self.events.clearRetainingCapacity();
        for (self.nodes.items) |*n| {
            n.phase = .pending;
            n.started_at_s = null;
            n.finished_at_s = null;
            n.elapsed_s = 0;
            n.start_emitted = false;
            n.finish_emitted = false;
        }
        for (self.markers.items) |*m| m.fired = false;
    }

    /// Filter out stale events from prior attempts or disposed owner generations.
    pub fn isEventCurrent(self: *const Timeline, ev: TimelineEvent) bool {
        return ev.attempt == self.attempt and ev.owner_generation == self.owner_generation;
    }

    /// Side-effect-free query returning normalized progress of `node` at arbitrary `query_time_s`.
    pub fn sampleNodeProgress(self: *const Timeline, node: NodeIndex, query_time_s: f64) f64 {
        if (node >= self.nodes.items.len or query_time_s < 0) return 0;
        const n = self.nodes.items[node];
        const st = self.computeStaticStart(node) orelse return 0;
        if (query_time_s < st) return 0;
        if (n.duration_s == 0) return 1.0;
        return std.math.clamp((query_time_s - st) / n.duration_s, 0.0, 1.0);
    }

    fn computeStaticStart(self: *const Timeline, node: NodeIndex) ?f64 {
        var guard: usize = 0;
        var curr = node;
        var acc: f64 = 0;
        while (guard <= self.nodes.items.len) : (guard += 1) {
            const n = self.nodes.items[curr];
            switch (n.condition) {
                .absolute => |t| return acc + t,
                .after_start => |d| {
                    acc += d.offset_s;
                    curr = d.node;
                },
                .after_finish => |d| {
                    acc += d.offset_s + self.nodes.items[d.node].duration_s;
                    curr = d.node;
                },
            }
        }
        return null;
    }

    pub fn drainEvents(self: *Timeline, out: *std.ArrayList(TimelineEvent)) !void {
        for (self.events.items) |ev| {
            if (self.isEventCurrent(ev)) {
                try out.append(self.allocator, ev);
            } else {
                self.stale_events_dropped += 1;
            }
        }
        self.events.clearRetainingCapacity();
    }
};

test "timeline DAG rejects cycles, rejects unbounded after_finish, cascades zero-duration nodes, and guards restart" {
    var tl = Timeline.init(std.testing.allocator, 7);
    defer tl.deinit();

    const a = try tl.addNode(1, .{ .absolute = 0.0 }, 0.2, false);
    const z = try tl.addNode(2, .{ .after_finish = .{ .node = a, .offset_s = 0.0 } }, 0.0, false);
    const b = try tl.addNode(3, .{ .after_finish = .{ .node = z, .offset_s = 0.05 } }, 0.1, false);
    const loop = try tl.addNode(4, .{ .absolute = 0.0 }, 1.0, true);

    try std.testing.expectError(error.CycleDetected, tl.setCondition(a, .{ .after_finish = .{ .node = b } }));
    try std.testing.expectError(error.UnboundedPredecessor, tl.addNode(5, .{ .after_finish = .{ .node = loop } }, 0.1, false));
    try tl.addMarker(99, 0.1);

    try tl.advanceDt(0.22); // a finishes, z cascades immediately, b starts at 0.25 (not yet)
    try std.testing.expectEqual(NodePhase.finished, tl.nodes.items[a].phase);
    try std.testing.expectEqual(NodePhase.finished, tl.nodes.items[z].phase);
    try std.testing.expectEqual(NodePhase.pending, tl.nodes.items[b].phase);

    // Save old event from attempt 1, restart, ensure stale detection rejects it.
    const old_ev = tl.events.items[0];
    tl.restart();
    try std.testing.expect(!tl.isEventCurrent(old_ev));

    // Skip completes bounded nodes once even with zero rendered frames.
    try tl.skip();
    try std.testing.expect(tl.finished);
    const before_count = tl.events.items.len;
    try tl.skip(); // idempotent
    try std.testing.expectEqual(before_count, tl.events.items.len);
}
