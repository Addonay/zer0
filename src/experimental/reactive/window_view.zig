//! Multi-window derived presentation tracker over shared model cells.
//! Hiding a window marks it stale cheaply without freezing the shared model or
//! blocking visible windows; resuming reconciles against the newest revision
//! (spec/40-reactivity.md).
const std = @import("std");
const ids = @import("../../reactive/ids.zig");
const graph_mod = @import("../../reactive/graph.zig");
const scope_mod = @import("../../reactive/scope.zig");

pub const WindowState = enum {
    visible,
    hidden,
    closed,
};

pub const WindowView = struct {
    graph: *graph_mod.Graph,
    scope: scope_mod.Scope,
    namespace: ids.Namespace,
    state: WindowState = .visible,
    last_reconciled_rev: u64 = 0,
    stale: bool = false,
    /// Owned binding/effect nodes suspended while hidden.
    tracked_nodes: std.ArrayList(ids.NodeId) = .empty,

    pub fn init(scopes: *scope_mod.ScopeTree, namespace: ids.Namespace) !WindowView {
        const s = try scopes.createRoot();
        return .{
            .graph = scopes.graph,
            .scope = s,
            .namespace = namespace,
            .last_reconciled_rev = scopes.graph.currentRevision(),
        };
    }

    pub fn deinit(self: *WindowView) void {
        self.tracked_nodes.deinit(self.graph.allocator);
        if (self.state != .closed) {
            self.scope.dispose();
            self.state = .closed;
        }
        self.* = undefined;
    }

    /// Track a derived effect or binding owned by this window so visibility
    /// changes suspend/resume its execution cheaply.
    pub fn trackNode(self: *WindowView, node_id: ids.NodeId) !void {
        try self.tracked_nodes.append(self.graph.allocator, node_id);
        if (self.state == .hidden) {
            if (self.graph.resolveNode(node_id)) |rec| rec.suspended = true;
        }
    }

    /// Hide the window: mark stale without tearing down shared model state.
    pub fn hide(self: *WindowView) void {
        if (self.state != .visible) return;
        self.state = .hidden;
        for (self.tracked_nodes.items) |nid| {
            if (self.graph.resolveNode(nid)) |rec| rec.suspended = true;
        }
    }

    /// Notify that a shared model revision advanced while hidden.
    pub fn markStaleIfHidden(self: *WindowView) void {
        if (self.state == .hidden and self.graph.currentRevision() != self.last_reconciled_rev) {
            self.stale = true;
        }
    }

    /// Resume visibility and reconcile against the newest committed revision.
    /// Returns `true` when catch-up work was needed.
    pub fn show(self: *WindowView) !bool {
        if (self.state == .closed) return error.InvalidScope;
        const was_hidden = self.state == .hidden;
        self.state = .visible;
        for (self.tracked_nodes.items) |nid| {
            if (self.graph.resolveNode(nid)) |rec| {
                rec.suspended = false;
                if (was_hidden and self.stale) {
                    rec.state = .check;
                }
            }
        }
        const needed = self.stale or self.graph.currentRevision() != self.last_reconciled_rev;
        if (needed) {
            // Re-run tracked bindings and effects cleanly on the newest revision.
            for (self.tracked_nodes.items) |nid| {
                const rec = self.graph.resolveNode(nid) orelse continue;
                if (rec.kind == .effect) {
                    _ = try self.graph.runEffectIfNeeded(nid);
                } else if (rec.kind == .binding) {
                    rec.state = .dirty;
                    try self.graph.pending_bindings.append(self.graph.allocator, nid);
                }
            }
            _ = try self.graph.flushBindings();
            self.last_reconciled_rev = self.graph.currentRevision();
            self.stale = false;
        }
        return needed;
    }

    pub fn close(self: *WindowView) void {
        if (self.state == .closed) return;
        self.state = .closed;
        self.scope.dispose();
        self.tracked_nodes.clearRetainingCapacity();
    }
};

test "hidden window defers updates without blocking visible sibling" {
    const batch = @import("../../reactive/batch.zig");
    const reads_mod = @import("../../reactive/reads.zig");
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = scope_mod.ScopeTree.init(&g);
    defer scopes.deinit();

    const shared = try (try scopes.createRoot()).cell(u32, 1);
    var win_a = try WindowView.init(&scopes, 1);
    defer win_a.deinit();
    var win_b = try WindowView.init(&scopes, 2);
    defer win_b.deinit();

    const Observer = struct {
        sig: @import("../../reactive/cell.zig").Cell(u32),
        out: *u32,
        runs: *usize,
        fn run(r: *reads_mod.Reads, s: @This()) anyerror!?graph_mod.CleanupFn {
            s.out.* = try r.get(s.sig);
            s.runs.* += 1;
            return null;
        }
    };

    var out_a: u32 = 0;
    var runs_a: usize = 0;
    var out_b: u32 = 0;
    var runs_b: usize = 0;

    const fx_a = try win_a.scope.effect(Observer{ .sig = shared, .out = &out_a, .runs = &runs_a }, Observer.run);
    const fx_b = try win_b.scope.effect(Observer{ .sig = shared, .out = &out_b, .runs = &runs_b }, Observer.run);
    try win_a.trackNode(ids.toNodeId(fx_a));
    try win_b.trackNode(ids.toNodeId(fx_b));
    _ = try g.runEffectIfNeeded(ids.toNodeId(fx_a));
    _ = try g.runEffectIfNeeded(ids.toNodeId(fx_b));

    win_b.hide();
    _ = try batch.setAndFlush(&g, shared, 5);
    win_b.markStaleIfHidden();

    // Window A updated immediately; hidden Window B stayed at 1.
    try std.testing.expectEqual(@as(u32, 5), out_a);
    try std.testing.expectEqual(@as(u32, 1), out_b);
    try std.testing.expect(win_b.stale);

    // Resuming Window B reconciles cleanly to revision 5.
    try std.testing.expect(try win_b.show());
    try std.testing.expectEqual(@as(u32, 5), out_b);
    try std.testing.expect(!win_b.stale);
}
