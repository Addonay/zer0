//! Typed `Effect` handle for post-commit side effects and cleanup ordering.
const std = @import("std");
const ids = @import("ids.zig");
const graph_mod = @import("graph.zig");
const reads_mod = @import("reads.zig");
const scope_mod = @import("scope.zig");

pub const Effect = struct {
    id: ids.EffectId,

    pub fn register(
        scope: scope_mod.Scope,
        ctx: anytype,
        comptime run_fn: fn (*reads_mod.Reads, @TypeOf(ctx)) anyerror!?graph_mod.CleanupFn,
    ) !Effect {
        return .{ .id = try scope.effect(ctx, run_fn) };
    }

    pub fn nodeId(self: Effect) ids.NodeId {
        return ids.toNodeId(self.id);
    }

    /// Run immediately if never executed or if any dependency changed.
    pub fn runNow(self: Effect, graph: *graph_mod.Graph) anyerror!bool {
        return graph.runEffectIfNeeded(self.nodeId());
    }

    pub fn setSuspended(self: Effect, graph: *graph_mod.Graph, suspended: bool) void {
        if (graph.resolveNode(self.nodeId())) |rec| {
            rec.suspended = suspended;
        }
    }

    pub fn dispose(self: Effect, graph: *graph_mod.Graph) void {
        graph.disposeNode(self.nodeId());
    }

    pub fn isAlive(self: Effect, graph: *const graph_mod.Graph) bool {
        return graph.isAlive(self.nodeId());
    }

    /// Watch a single typed source and invoke `callback(ctx, next, prev)` only
    /// when the source changes (or immediately when `immediate == true`).
    pub fn watch(
        comptime T: type,
        scope: scope_mod.Scope,
        source: @import("cell.zig").Read(T),
        ctx: anytype,
        comptime callback: fn (@TypeOf(ctx), T, ?T) void,
        immediate: bool,
    ) !Effect {
        const Ctx = @TypeOf(ctx);
        const State = struct {
            src: @import("cell.zig").Read(T),
            user: Ctx,
            immediate: bool,
            prev: ?T = null,
            primed: bool = false,
            fn run(r: *reads_mod.Reads, s: *@This()) anyerror!?graph_mod.CleanupFn {
                const next = try r.get(s.src);
                if (!s.primed) {
                    s.primed = true;
                    if (!s.immediate) {
                        s.prev = next;
                        return null;
                    }
                }
                const old = s.prev;
                s.prev = next;
                callback(s.user, next, old);
                return null;
            }
        };
        const id = try scope.effectMut(State{ .src = source, .user = ctx, .immediate = immediate }, State.run);
        return .{ .id = id };
    }

    /// One-shot effect: fires once when its condition becomes true (or on first
    /// run) and then marks itself suspended/disposed cleanly.
    pub fn once(
        comptime T: type,
        scope: scope_mod.Scope,
        source: @import("cell.zig").Read(T),
        ctx: anytype,
        comptime predicate: fn (T) bool,
        comptime callback: fn (@TypeOf(ctx), T) void,
    ) !Effect {
        const Ctx = @TypeOf(ctx);
        const State = struct {
            src: @import("cell.zig").Read(T),
            user: Ctx,
            fired: bool = false,
            fn run(r: *reads_mod.Reads, s: *@This()) anyerror!?graph_mod.CleanupFn {
                if (s.fired) return null;
                const value = try r.get(s.src);
                if (predicate(value)) {
                    s.fired = true;
                    callback(s.user, value);
                }
                return null;
            }
        };
        const id = try scope.effectMut(State{ .src = source, .user = ctx }, State.run);
        return .{ .id = id };
    }
};

test "effect watch delivers previous and next values and once fires once" {
    const batch = @import("batch.zig");
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = scope_mod.ScopeTree.init(&g);
    defer scopes.deinit();

    const root = try scopes.createRoot();
    const num = try root.cell(i64, 1);

    const Log = struct {
        last_next: i64 = 0,
        last_prev: ?i64 = null,
        calls: usize = 0,
        once_val: i64 = 0,
        once_calls: usize = 0,
        fn onChange(self: *@This(), next: i64, prev: ?i64) void {
            self.last_next = next;
            self.last_prev = prev;
            self.calls += 1;
        }
        fn gte5(v: i64) bool {
            return v >= 5;
        }
        fn onOnce(self: *@This(), v: i64) void {
            self.once_val = v;
            self.once_calls += 1;
        }
    };
    var log = Log{};
    const w = try Effect.watch(i64, root, num.readOnly(), &log, Log.onChange, false);
    const o = try Effect.once(i64, root, num.readOnly(), &log, Log.gte5, Log.onOnce);
    _ = try w.runNow(&g);
    _ = try o.runNow(&g);
    try std.testing.expectEqual(@as(usize, 0), log.calls);
    try std.testing.expectEqual(@as(usize, 0), log.once_calls);

    _ = try batch.setAndFlush(&g, num, 3);
    try std.testing.expectEqual(@as(usize, 1), log.calls);
    try std.testing.expectEqual(@as(i64, 3), log.last_next);
    try std.testing.expectEqual(@as(?i64, 1), log.last_prev);
    try std.testing.expectEqual(@as(usize, 0), log.once_calls);

    _ = try batch.setAndFlush(&g, num, 7);
    try std.testing.expectEqual(@as(usize, 1), log.once_calls);
    try std.testing.expectEqual(@as(i64, 7), log.once_val);

    _ = try batch.setAndFlush(&g, num, 9);
    try std.testing.expectEqual(@as(usize, 1), log.once_calls);
}

test "effect runs cleanup before re-entering on dependency change" {
    const cell_mod = @import("cell.zig");
    const batch = @import("batch.zig");
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = scope_mod.ScopeTree.init(&g);
    defer scopes.deinit();

    var log_buf: [8]u8 = undefined;
    var log_len: usize = 0;
    const State = struct {
        sig: cell_mod.Cell(i64),
        buf: *[8]u8,
        len: *usize,
        fn cleanup(_: ?*anyopaque) void {}
        fn run(r: *reads_mod.Reads, s: @This()) anyerror!?graph_mod.CleanupFn {
            const v = try r.get(s.sig);
            s.buf[s.len.*] = @intCast('0' + @as(u8, @intCast(v)));
            s.len.* += 1;
            return cleanup;
        }
    };

    const root = try scopes.createRoot();
    const sig = try root.cell(i64, 1);
    const fx = try Effect.register(root, State{ .sig = sig, .buf = &log_buf, .len = &log_len }, State.run);
    try std.testing.expect(try fx.runNow(&g));
    try std.testing.expectEqual(@as(u64, 0), g.stats.effect_cleanups);

    _ = try batch.setAndFlush(&g, sig, 2);
    try std.testing.expectEqual(@as(u64, 1), g.stats.effect_cleanups);
    try std.testing.expectEqual(@as(u64, 2), g.stats.effect_runs);
    try std.testing.expectEqualStrings("12", log_buf[0..log_len]);
}
