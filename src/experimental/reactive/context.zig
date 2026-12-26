//! Scoped dependency injection / context propagation walking `ScopeTree`
//! ancestors with lexical shadowing, deterministic type checks, and reactive
//! `provideCell`/`useRead` helpers. Zero global mutable state.
const std = @import("std");
const ids = @import("../../reactive/ids.zig");
const equality = @import("../../reactive/equality.zig");
const value_store = @import("../../reactive/value_store.zig");
const cell_mod = @import("../../reactive/cell.zig");
const scope_mod = @import("../../reactive/scope.zig");

const Binding = struct {
    scope: ids.ScopeId,
    type_id: ids.TypeId,
    box: value_store.Box,
};

/// Stores typed context values attached to scopes in a `ScopeTree`.
/// Disposed scope entries are pruned automatically during lookup or explicit sweep.
pub const ContextStore = struct {
    allocator: std.mem.Allocator,
    entries: std.ArrayList(Binding) = .empty,

    pub fn init(allocator: std.mem.Allocator) ContextStore {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *ContextStore) void {
        for (self.entries.items) |*entry| {
            entry.box.deinit(self.allocator);
        }
        self.entries.deinit(self.allocator);
        self.* = undefined;
    }

    /// Provide a plain value of type `T` on `scope`, shadowing any ancestor value.
    pub fn provide(self: *ContextStore, scope: scope_mod.Scope, comptime T: type, value: T) !void {
        if (!scope.isAlive()) return error.InvalidScope;
        const tid = ids.TypeId.of(T);
        var box = try value_store.Box.init(T, self.allocator, value, equality.defaultPolicy(T));
        errdefer box.deinit(self.allocator);

        for (self.entries.items) |*entry| {
            if (entry.scope.eql(scope.id) and entry.type_id.eql(tid)) {
                entry.box.deinit(self.allocator);
                entry.box = box;
                return;
            }
        }
        try self.entries.append(self.allocator, .{
            .scope = scope.id,
            .type_id = tid,
            .box = box,
        });
    }

    /// Provide a reactive `Read(T)` source under `scope` for reactive theming/config.
    pub fn provideRead(self: *ContextStore, scope: scope_mod.Scope, comptime T: type, source: cell_mod.Read(T)) !void {
        try self.provide(scope, cell_mod.Read(T), source);
    }

    /// Provide a mutable `Cell(T)` as a read-only `Read(T)` context value.
    pub fn provideCell(self: *ContextStore, scope: scope_mod.Scope, comptime T: type, cell: cell_mod.Cell(T)) !void {
        try self.provide(scope, cell_mod.Read(T), cell.readOnly());
    }

    /// Look up the nearest ancestor binding of type `T` starting at `scope`.
    pub fn use(self: *const ContextStore, scope: scope_mod.Scope, comptime T: type) ?T {
        const tid = ids.TypeId.of(T);
        var curr: ?scope_mod.Scope = scope;
        while (curr) |s| : (curr = s.parent()) {
            for (self.entries.items) |*entry| {
                if (entry.scope.eql(s.id) and entry.type_id.eql(tid)) {
                    const ptr = entry.box.asConstPtr(T) orelse return null;
                    return ptr.*;
                }
            }
        }
        return null;
    }

    /// Look up the nearest ancestor `Read(T)` context signal.
    pub fn useRead(self: *const ContextStore, scope: scope_mod.Scope, comptime T: type) ?cell_mod.Read(T) {
        return self.use(scope, cell_mod.Read(T));
    }

    /// Look up a context value, returning `error.ContextMissing` if none found.
    pub fn require(self: *const ContextStore, scope: scope_mod.Scope, comptime T: type) !T {
        return self.use(scope, T) orelse error.ContextMissing;
    }

    /// Remove bindings attached to disposed scopes. Returns removed count.
    pub fn pruneDeadScopes(self: *ContextStore, tree: *const scope_mod.ScopeTree) usize {
        var removed: usize = 0;
        var i: usize = 0;
        while (i < self.entries.items.len) {
            if (!tree.isAlive(self.entries.items[i].scope)) {
                var entry = self.entries.swapRemove(i);
                entry.box.deinit(self.allocator);
                removed += 1;
            } else {
                i += 1;
            }
        }
        return removed;
    }

    pub fn count(self: *const ContextStore) usize {
        return self.entries.items.len;
    }
};

test "context store inherits from ancestors, shadows locally, and prunes dead scopes" {
    const graph_mod = @import("../../reactive/graph.zig");
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = scope_mod.ScopeTree.init(&g);
    defer scopes.deinit();
    var ctx = ContextStore.init(std.testing.allocator);
    defer ctx.deinit();

    const Theme = struct { accent: u32 };
    const root = try scopes.createRoot();
    const panel = try root.child(ids.Key.name("panel"));
    const button = try panel.child(ids.Key.name("button"));

    try ctx.provide(root, Theme, .{ .accent = 0x111111 });
    try std.testing.expectEqual(@as(u32, 0x111111), (try ctx.require(button, Theme)).accent);

    // Shadow on middle scope.
    try ctx.provide(panel, Theme, .{ .accent = 0xff5500 });
    try std.testing.expectEqual(@as(u32, 0xff5500), ctx.use(button, Theme).?.accent);
    try std.testing.expectEqual(@as(u32, 0x111111), ctx.use(root, Theme).?.accent);

    // Reactive cell propagation via context.
    const font_scale = try root.cell(f32, 1.25);
    try ctx.provideCell(root, f32, font_scale);
    const scale_read = ctx.useRead(button, f32).?;
    try std.testing.expectEqual(@as(f32, 1.25), try scale_read.peek(&g));

    panel.dispose();
    try std.testing.expectEqual(@as(usize, 1), ctx.pruneDeadScopes(&scopes));
    try std.testing.expectEqual(@as(usize, 2), ctx.count());
}
