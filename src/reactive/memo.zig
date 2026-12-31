//! Lazy derived `Memo(T)` handle using push-and-check validation with dynamic
//! dependency tracking, cycle detection, and equality-preserving version reuse.
const std = @import("std");
const ids = @import("ids.zig");
const equality = @import("equality.zig");
const graph_mod = @import("graph.zig");
const value_store = @import("value_store.zig");
const reads_mod = @import("reads.zig");
const cell_mod = @import("cell.zig");

/// A value computed from cells and other memos. It runs when it is read after
/// one of them changed, and those who follow it only hear of a new result.
pub fn Memo(comptime T: type) type {
    return struct {
        pub const ValueType = T;

        id: ids.MemoId,
        graph: *graph_mod.Graph,

        const Self = @This();

        fn Payload(comptime Ctx: type) type {
            return struct {
                ctx: Ctx,
                policy: equality.ErasedPolicy,
            };
        }

        /// Create a memo computing `compute_fn(r, ctx) !T` using default equality.
        pub fn create(
            graph: *graph_mod.Graph,
            ctx: anytype,
            comptime compute_fn: fn (*reads_mod.Reads, @TypeOf(ctx)) anyerror!T,
        ) !Self {
            return createWithPolicy(graph, ctx, compute_fn, equality.defaultPolicy(T));
        }

        /// Create a memo with statically declared initial dependencies so cold
        /// evaluation of deep chains (10,000+) stays iterative without OS recursion.
        pub fn createWithDeps(
            graph: *graph_mod.Graph,
            ctx: anytype,
            comptime compute_fn: fn (*reads_mod.Reads, @TypeOf(ctx)) anyerror!T,
            initial_deps: []const ids.NodeId,
        ) !Self {
            const self = try createWithPolicy(graph, ctx, compute_fn, equality.defaultPolicy(T));
            errdefer graph.disposeNode(self.nodeId());
            const sub_ref = ids.NodeRef.fromId(self.nodeId());
            for (initial_deps) |dep_id| {
                const res = try graph.edges.connect(ids.NodeRef.fromId(dep_id), sub_ref, 0);
                if (res.created) graph.stats.edges_added += 1;
            }
            if (initial_deps.len > 0) {
                if (graph.resolveNode(self.nodeId())) |rec| {
                    rec.state = .check;
                }
            }
            return self;
        }

        /// Create a memo with an explicit equality policy.
        pub fn createWithPolicy(
            graph: *graph_mod.Graph,
            ctx: anytype,
            comptime compute_fn: fn (*reads_mod.Reads, @TypeOf(ctx)) anyerror!T,
            policy: equality.ErasedPolicy,
        ) !Self {
            const Ctx = @TypeOf(ctx);
            const Boxed = Payload(Ctx);
            const payload = try graph.allocator.create(Boxed);
            payload.* = .{ .ctx = ctx, .policy = policy };
            errdefer graph.allocator.destroy(payload);

            const id = try graph.createMemo(
                T,
                payload,
                struct {
                    fn destroy(allocator: std.mem.Allocator, raw: *anyopaque) void {
                        const typed: *Boxed = @ptrCast(@alignCast(raw));
                        allocator.destroy(typed);
                    }
                }.destroy,
                struct {
                    fn compute(
                        g: *graph_mod.Graph,
                        _: ids.NodeId,
                        raw_ctx: ?*anyopaque,
                        collector: *graph_mod.ReadCollector,
                        out_box: *?value_store.Box,
                    ) anyerror!void {
                        const typed: *Boxed = @ptrCast(@alignCast(raw_ctx.?));
                        var r = reads_mod.Reads.init(g, collector);
                        const result = try compute_fn(&r, typed.ctx);
                        out_box.* = try value_store.Box.init(T, g.allocator, result, typed.policy);
                    }
                }.compute,
                policy,
            );
            return .{ .id = id, .graph = graph };
        }

        /// The memo's place in the graph.
        pub fn nodeId(self: Self) ids.NodeId {
            return ids.toNodeId(self.id);
        }

        /// The same as a `Read(T)`, for code that takes either.
        pub fn readOnly(self: Self) cell_mod.Read(T) {
            return cell_mod.Read(T).fromMemo(self.id);
        }

        /// Tracked read inside another memo, effect, binding, or view build.
        pub fn readWith(self: Self, r: *reads_mod.Reads) anyerror!T {
            return r.getMemo(T, self.id);
        }

        /// Evaluate if stale and return the coherent value without subscribing.
        pub fn get(self: Self) anyerror!T {
            return self.peek(self.graph);
        }

        /// `get` against an explicit graph.
        pub fn peek(self: Self, graph: *graph_mod.Graph) anyerror!T {
            try graph.ensureCurrent(self.nodeId());
            const rec = graph.resolveNodeConst(self.nodeId()) orelse return error.StaleHandle;
            if (rec.kind != .memo or !rec.has_value) return error.StaleHandle;
            return (rec.value.asConstPtr(T) orelse return error.TypeMismatch).*;
        }

        /// Goes up each time the result changes. Null when the memo is gone.
        pub fn revision(self: Self, graph: *const graph_mod.Graph) ?u64 {
            const rec = graph.resolveNodeConst(self.nodeId()) orelse return null;
            return rec.value_rev;
        }
    };
}

test "memo computes lazily and caches across repeated reads" {
    const State = struct {
        a: cell_mod.Cell(i64),
        calls: *usize,
        fn double(r: *reads_mod.Reads, s: @This()) anyerror!i64 {
            s.calls.* += 1;
            return (try r.get(s.a)) * 2;
        }
    };
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    var calls: usize = 0;
    const a = try cell_mod.Cell(i64).create(&g, 7);
    const m = try Memo(i64).create(&g, State{ .a = a, .calls = &calls }, State.double);
    // Lazy: not evaluated until first read.
    try std.testing.expectEqual(@as(usize, 0), calls);
    try std.testing.expectEqual(@as(i64, 14), try m.get());
    try std.testing.expectEqual(@as(usize, 1), calls);
    try std.testing.expectEqual(@as(i64, 14), try m.get());
    try std.testing.expectEqual(@as(usize, 1), calls);
}
