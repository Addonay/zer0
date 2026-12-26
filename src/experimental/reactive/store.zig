//! External store snapshots with monotonically increasing `Stamp`s and
//! bounded retry when producer stamps change during preparation
//! (spec/40-reactivity.md).
const std = @import("std");
const ids = @import("../../reactive/ids.zig");
const equality = @import("../../reactive/equality.zig");
const graph_mod = @import("../../reactive/graph.zig");
const value_store = @import("../../reactive/value_store.zig");
const reads_mod = @import("../../reactive/reads.zig");
const cell_mod = @import("../../reactive/cell.zig");

pub fn Snapshot(comptime T: type) type {
    return struct {
        value: T,
        stamp: ids.Stamp,
    };
}

/// Producer-owned snapshot container with monotonic stamp.
pub fn ExternalProducer(comptime T: type) type {
    return struct {
        value: T,
        stamp: ids.Stamp = .{ .version = 1, .generation = 1 },

        const Self = @This();

        pub fn init(initial: T) Self {
            return .{ .value = initial };
        }

        pub fn update(self: *Self, next: T) void {
            self.value = next;
            self.stamp.bump();
        }

        pub fn snapshot(self: *const Self) Snapshot(T) {
            return .{ .value = self.value, .stamp = self.stamp };
        }
    };
}

/// Reactive mirror node synced once per transaction/prepare boundary.
pub fn ExternalStore(comptime T: type) type {
    return struct {
        pub const ValueType = T;

        id: ids.ExternalId,

        const Self = @This();

        fn Adapter(comptime P: type) type {
            return struct {
                producer: *const P,
                policy: equality.ErasedPolicy,
                read_fn: *const fn (*const P) Snapshot(T),
            };
        }

        pub fn bind(
            graph: *graph_mod.Graph,
            producer: *const ExternalProducer(T),
        ) !Self {
            return bindWithPolicy(graph, producer, equality.defaultPolicy(T));
        }

        pub fn bindWithPolicy(
            graph: *graph_mod.Graph,
            producer: *const ExternalProducer(T),
            policy: equality.ErasedPolicy,
        ) !Self {
            const snap = producer.snapshot();
            var box = try value_store.Box.init(T, graph.allocator, snap.value, policy);
            errdefer box.deinit(graph.allocator);

            const A = Adapter(ExternalProducer(T));
            const adapter = try graph.allocator.create(A);
            adapter.* = .{
                .producer = producer,
                .policy = policy,
                .read_fn = struct {
                    fn read(p: *const ExternalProducer(T)) Snapshot(T) {
                        return p.snapshot();
                    }
                }.read,
            };
            errdefer graph.allocator.destroy(adapter);

            const node_id = try graph.allocNode(.external, .clean);
            const rec = &graph.nodes.items[node_id.slot];
            rec.has_value = true;
            rec.value = box;
            rec.value_rev = 1;
            rec.external_stamp = snap.stamp;
            rec.ctx = adapter;
            rec.destroy_ctx = struct {
                fn destroy(allocator: std.mem.Allocator, raw: *anyopaque) void {
                    const typed: *A = @ptrCast(@alignCast(raw));
                    allocator.destroy(typed);
                }
            }.destroy;
            rec.external_refresh_fn = struct {
                fn refresh(g: *graph_mod.Graph, nid: ids.NodeId, raw: *anyopaque) anyerror!bool {
                    const typed: *A = @ptrCast(@alignCast(raw));
                    const next = typed.read_fn(typed.producer);
                    const nrec = g.resolveNode(nid) orelse return false;
                    if (nrec.external_stamp.eql(next.stamp)) return false;

                    var candidate = try value_store.Box.init(T, g.allocator, next.value, typed.policy);
                    defer candidate.deinit(g.allocator);
                    nrec.external_stamp = next.stamp;
                    const changed = try nrec.value.swapIfChanged(&candidate);
                    if (changed) {
                        nrec.value_rev += 1;
                        if (nrec.value_rev == 0) nrec.value_rev = 1;
                        const wave_id = g.nextWave();
                        try g.propagateChanged(nid, wave_id);
                    }
                    return changed;
                }
            }.refresh;
            try graph.externals.append(graph.allocator, node_id);
            return .{ .id = ids.castNodeId(ids.ExternalId, node_id) };
        }

        pub fn nodeId(self: Self) ids.NodeId {
            return ids.toNodeId(self.id);
        }

        pub fn readOnly(self: Self) cell_mod.Read(T) {
            return cell_mod.Read(T).fromExternal(self.id);
        }

        pub fn readWith(self: Self, r: *reads_mod.Reads) anyerror!T {
            return r.getExternal(T, self.id);
        }

        pub fn sync(self: Self, graph: *graph_mod.Graph) anyerror!bool {
            const rec = graph.resolveNode(self.nodeId()) orelse return error.StaleHandle;
            const refresh = rec.external_refresh_fn orelse return false;
            return refresh(graph, self.nodeId(), rec.ctx.?);
        }
    };
}

/// Sync all live external stores once. Returns count that actually changed.
pub fn syncAll(graph: *graph_mod.Graph) anyerror!usize {
    var changed: usize = 0;
    var i: usize = 0;
    while (i < graph.externals.items.len) {
        const node_id = graph.externals.items[i];
        const rec = graph.resolveNode(node_id) orelse {
            _ = graph.externals.swapRemove(i);
            continue;
        };
        i += 1;
        if (rec.external_refresh_fn) |refresh| {
            if (try refresh(graph, node_id, rec.ctx.?)) changed += 1;
        }
    }
    return changed;
}

/// Prepare derived output against external snapshots with bounded retry.
/// If stamps keep churning past `graph.max_retries`, retains previous coherent
/// output and records `retry_limit_exceeded`.
pub fn prepareWithRetry(
    graph: *graph_mod.Graph,
    ctx: anytype,
    comptime prepare_fn: fn (@TypeOf(ctx)) anyerror!void,
) !bool {
    var attempt: u32 = 0;
    while (attempt <= graph.max_retries) : (attempt += 1) {
        _ = try syncAll(graph);
        try prepare_fn(ctx);
        const churned = try syncAll(graph);
        if (churned == 0) return true;
        graph.stats.retries += 1;
    }
    graph.diagnostic.clear();
    graph.diagnostic.kind = .retry_limit_exceeded;
    graph.diagnostic.retries = graph.max_retries;
    graph.diagnostic.setMessage("external store churn exceeded retry budget ({d})", .{graph.max_retries});
    return false;
}

test "external store retries boundedly under continuous churn" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    g.max_retries = 3;

    var prod = ExternalProducer(u32).init(1);
    const ext = try ExternalStore(u32).bind(&g, &prod);
    _ = ext;

    const Churn = struct {
        p: *ExternalProducer(u32),
        counter: u32 = 10,
        fn run(self: *@This()) anyerror!void {
            self.counter += 1;
            self.p.update(self.counter);
        }
    };
    var churn = Churn{ .p = &prod };
    const settled = try prepareWithRetry(&g, &churn, Churn.run);
    try std.testing.expect(!settled);
    try std.testing.expectEqual(@as(u64, 4), g.stats.retries);
    try std.testing.expectEqual(@import("../../reactive/errors.zig").DiagnosticKind.retry_limit_exceeded, g.diagnostic.kind);
}
