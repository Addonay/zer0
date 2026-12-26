//! Typed finite state machine / statechart primitive (`Machine(S, E, Ctx)`)
//! with deterministic transitions, guard predicates, entry/exit hooks,
//! reactive state cell exposure, and a bounded transition trace ring.
const std = @import("std");
const graph_mod = @import("../../reactive/graph.zig");
const cell_mod = @import("../../reactive/cell.zig");
const tx_mod = @import("../../reactive/tx.zig");

pub fn TransitionRule(comptime S: type, comptime E: type, comptime Ctx: type) type {
    return struct {
        from: S,
        event: E,
        to: S,
        /// Optional guard predicate; transition fires only if it returns true.
        guard: ?*const fn (*const Ctx) bool = null,
        /// Optional side effect executed between exit and entry hooks.
        action: ?*const fn (*Ctx) void = null,
        /// Internal transition runs `action` without firing exit/entry hooks.
        internal: bool = false,
    };
}

pub fn TraceRecord(comptime S: type, comptime E: type) type {
    return struct {
        from: S,
        event: E,
        to: S,
        accepted: bool,
    };
}

/// Deterministic FSM synchronized with a reactive `Cell(S)`.
pub fn Machine(comptime S: type, comptime E: type, comptime Ctx: type) type {
    return struct {
        graph: *graph_mod.Graph,
        state: S,
        ctx: Ctx,
        rules: []const TransitionRule(S, E, Ctx),
        state_cell: cell_mod.Cell(S),
        on_exit: ?*const fn (S, *Ctx) void = null,
        on_enter: ?*const fn (S, *Ctx) void = null,
        trace: [trace_cap]TraceRecord(S, E) = undefined,
        trace_len: usize = 0,
        trace_head: usize = 0,
        transitions_taken: u64 = 0,
        transitions_rejected: u64 = 0,

        pub const trace_cap: usize = 32;
        const Self = @This();

        pub fn init(
            graph: *graph_mod.Graph,
            initial: S,
            ctx: Ctx,
            rules: []const TransitionRule(S, E, Ctx),
        ) !Self {
            const cell = try cell_mod.Cell(S).create(graph, initial);
            return .{
                .graph = graph,
                .state = initial,
                .ctx = ctx,
                .rules = rules,
                .state_cell = cell,
            };
        }

        pub fn deinit(self: *Self) void {
            self.graph.disposeNode(self.state_cell.nodeId());
            self.* = undefined;
        }

        pub fn current(self: *const Self) S {
            return self.state;
        }

        pub fn stateCell(self: *const Self) cell_mod.Read(S) {
            return self.state_cell.readOnly();
        }

        pub fn canSend(self: *const Self, event: E) bool {
            for (self.rules) |rule| {
                if (!std.meta.eql(rule.from, self.state)) continue;
                if (!std.meta.eql(rule.event, event)) continue;
                if (rule.guard) |guard| {
                    if (!guard(&self.ctx)) continue;
                }
                return true;
            }
            return false;
        }

        /// Dispatch `event`. Returns `true` when a matching rule fired.
        pub fn send(self: *Self, event: E) !bool {
            for (self.rules) |rule| {
                if (!std.meta.eql(rule.from, self.state)) continue;
                if (!std.meta.eql(rule.event, event)) continue;
                if (rule.guard) |guard| {
                    if (!guard(&self.ctx)) continue;
                }

                const from = self.state;
                const to = rule.to;
                if (!rule.internal) {
                    if (self.on_exit) |exit_fn| exit_fn(from, &self.ctx);
                }
                if (rule.action) |act| act(&self.ctx);
                self.state = to;
                if (!rule.internal) {
                    if (self.on_enter) |enter_fn| enter_fn(to, &self.ctx);
                    var tx = try tx_mod.Tx.begin(self.graph);
                    defer tx.deinit();
                    try tx.set(self.state_cell, to);
                    _ = try tx.commit();
                }
                self.transitions_taken += 1;
                self.recordTrace(.{ .from = from, .event = event, .to = to, .accepted = true });
                return true;
            }

            self.transitions_rejected += 1;
            self.recordTrace(.{ .from = self.state, .event = event, .to = self.state, .accepted = false });
            return false;
        }

        fn recordTrace(self: *Self, rec: TraceRecord(S, E)) void {
            const pos = (self.trace_head + self.trace_len) % trace_cap;
            if (self.trace_len == trace_cap) {
                self.trace_head = (self.trace_head + 1) % trace_cap;
            } else {
                self.trace_len += 1;
            }
            self.trace[pos] = rec;
        }

        pub fn traceAt(self: *const Self, idx: usize) TraceRecord(S, E) {
            std.debug.assert(idx < self.trace_len);
            return self.trace[(self.trace_head + idx) % trace_cap];
        }
    };
}

test "fsm enforces guards, entry/exit hooks, internal transitions, and tracing" {
    const State = enum { idle, loading, ready, error_state };
    const Event = enum { fetch, resolve, fail, retry, ping };
    const Ctx = struct {
        can_retry: bool = true,
        exits: usize = 0,
        enters: usize = 0,
        pings: usize = 0,
        fn allowRetry(c: *const @This()) bool {
            return c.can_retry;
        }
        fn bumpPing(c: *@This()) void {
            c.pings += 1;
        }
        fn onExit(_: State, c: *@This()) void {
            c.exits += 1;
        }
        fn onEnter(_: State, c: *@This()) void {
            c.enters += 1;
        }
    };

    const rules = [_]TransitionRule(State, Event, Ctx){
        .{ .from = .idle, .event = .fetch, .to = .loading },
        .{ .from = .loading, .event = .resolve, .to = .ready },
        .{ .from = .loading, .event = .fail, .to = .error_state },
        .{ .from = .error_state, .event = .retry, .to = .loading, .guard = Ctx.allowRetry },
        .{ .from = .ready, .event = .ping, .to = .ready, .action = Ctx.bumpPing, .internal = true },
    };

    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    var fsm = try Machine(State, Event, Ctx).init(&g, .idle, .{}, &rules);
    defer fsm.deinit();
    fsm.on_exit = Ctx.onExit;
    fsm.on_enter = Ctx.onEnter;

    try std.testing.expect(!(try fsm.send(.resolve))); // invalid from idle
    try std.testing.expectEqual(@as(u64, 1), fsm.transitions_rejected);
    try std.testing.expect(try fsm.send(.fetch));
    try std.testing.expectEqual(State.loading, try fsm.stateCell().peek(&g));
    try std.testing.expect(try fsm.send(.fail));

    // Guard blocks retry when disallowed.
    fsm.ctx.can_retry = false;
    try std.testing.expect(!fsm.canSend(.retry));
    try std.testing.expect(!(try fsm.send(.retry)));
    fsm.ctx.can_retry = true;
    try std.testing.expect(try fsm.send(.retry));
    try std.testing.expect(try fsm.send(.resolve));

    // Internal transition runs action without firing exit/enter hooks.
    const exits_before = fsm.ctx.exits;
    const enters_before = fsm.ctx.enters;
    try std.testing.expect(try fsm.send(.ping));
    try std.testing.expectEqual(@as(usize, 1), fsm.ctx.pings);
    try std.testing.expectEqual(exits_before, fsm.ctx.exits);
    try std.testing.expectEqual(enters_before, fsm.ctx.enters);
}
