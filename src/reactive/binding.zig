//! Property bindings and explicit `Input(T)` unions per spec/39-authoring.md
//! and spec/40-reactivity.md. Literals allocate zero dependency edges; cells
//! and memos create narrow phase-targeted binding edges.
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");
const phase_mod = @import("phase.zig");
const graph_mod = @import("graph.zig");
const reads_mod = @import("reads.zig");
const cell_mod = @import("cell.zig");
const scope_mod = @import("scope.zig");

/// Opaque handle referencing an external animation track (owned by motion layer).
pub const TrackId = core.ids.Id(struct { _tag: u8 = 9 });

/// Explicit tagged input: fixed literal, reactive `Read(T)`, or motion track.
pub fn Input(comptime T: type) type {
    return union(enum) {
        fixed: T,
        source: cell_mod.Read(T),
        track: TrackId,

        pub fn fromValue(value: T) @This() {
            return .{ .fixed = value };
        }

        pub fn fromCell(cell: cell_mod.Cell(T)) @This() {
            return .{ .source = cell.readOnly() };
        }

        pub fn fromMemo(memo: anytype) @This() {
            return .{ .source = memo.readOnly() };
        }

        pub fn isDynamic(self: @This()) bool {
            return self != .fixed;
        }
    };
}

/// Destination slot descriptor pairing a node handle, property, phase, and
/// conservative dirty mask so e.g. foreground color only triggers `.paint`.
pub const Target = struct {
    node: ids.TargetId,
    property: ids.PropertyId,
    phase: phase_mod.Phase = .paint,
    dirty: core.flags.DirtySet = core.flags.DirtySet.initOne(.paint),

    pub fn paintOnly(node: ids.TargetId, property: ids.PropertyId) Target {
        return .{
            .node = node,
            .property = property,
            .phase = .paint,
            .dirty = core.flags.DirtySet.initOne(.paint),
        };
    }

    pub fn layoutAffecting(node: ids.TargetId, property: ids.PropertyId) Target {
        var mask = core.flags.DirtySet.empty;
        mask.insert(.measure);
        mask.insert(.layout);
        mask.insert(.paint);
        return .{
            .node = node,
            .property = property,
            .phase = .layout,
            .dirty = mask,
        };
    }

    pub fn textAffecting(node: ids.TargetId, property: ids.PropertyId) Target {
        var mask = core.flags.DirtySet.empty;
        mask.insert(.text);
        mask.insert(.measure);
        mask.insert(.paint);
        mask.insert(.semantics);
        return .{
            .node = node,
            .property = property,
            .phase = .measure,
            .dirty = mask,
        };
    }
};

/// Result of binding an `Input(T)`: literals return `null` (zero graph edge!).
pub const BindingHandle = struct {
    id: ?ids.BindingId = null,
    target: Target,

    pub fn isReactive(self: BindingHandle) bool {
        return self.id != null;
    }
};

/// Bind an `Input(T)` to `target`, writing updates via `apply_fn(target, value)`.
/// Fixed inputs apply immediately once and allocate zero reactive graph nodes.
pub fn bindInput(
    comptime T: type,
    scope: scope_mod.Scope,
    target: Target,
    input: Input(T),
    ctx: anytype,
    comptime apply_fn: fn (@TypeOf(ctx), Target, T) void,
) !BindingHandle {
    switch (input) {
        .fixed => |value| {
            apply_fn(ctx, target, value);
            return .{ .id = null, .target = target };
        },
        .track => {
            // Animation tracks are sampled by the motion/presenter stage directly.
            return .{ .id = null, .target = target };
        },
        .source => |src| {
            const Ctx = @TypeOf(ctx);
            const State = struct {
                source: cell_mod.Read(T),
                target: Target,
                user: Ctx,
                fn apply(r: *reads_mod.Reads, s: @This()) anyerror!void {
                    const value = try r.get(s.source);
                    apply_fn(s.user, s.target, value);
                }
            };
            const binding_id = try scope.binding(
                State{ .source = src, .target = target, .user = ctx },
                State.apply,
                target.phase,
                target.dirty,
            );
            // Perform initial pull immediately so destination matches committed value.
            const g = scope.graph();
            const rec = g.resolveNode(ids.toNodeId(binding_id)) orelse return error.StaleHandle;
            var collector = graph_mod.ReadCollector.init(g.allocator);
            defer collector.deinit();
            const bg = phase_mod.Guard.enter(&g.phase, target.phase);
            defer bg.exit();
            const init_val = try src.peek(g);
            apply_fn(ctx, target, init_val);
            try collector.record(src.node, g.resolveNodeConst(src.node).?.value_rev);
            try g.commitReadSet(ids.toNodeId(binding_id), collector.items());
            rec.state = .clean;
            return .{ .id = binding_id, .target = target };
        },
    }
}

test "fixed input allocates zero graph edges while reactive input routes dirty mask" {
    const batch = @import("batch.zig");
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = scope_mod.ScopeTree.init(&g);
    defer scopes.deinit();

    const Sink = struct {
        value: *u32,
        fn write(s: @This(), _: Target, v: u32) void {
            s.value.* = v;
        }
    };

    const root = try scopes.createRoot();
    var fixed_out: u32 = 0;
    const h_fixed = try bindInput(
        u32,
        root,
        Target.paintOnly(ids.TargetId.init(1, 1), 10),
        Input(u32).fromValue(7),
        Sink{ .value = &fixed_out },
        Sink.write,
    );
    try std.testing.expect(!h_fixed.isReactive());
    try std.testing.expectEqual(@as(u32, 7), fixed_out);
    try std.testing.expectEqual(@as(usize, 0), g.edges.live_count);

    var live_out: u32 = 0;
    const color = try root.cell(u32, 0x112233);
    const h_live = try bindInput(
        u32,
        root,
        Target.paintOnly(ids.TargetId.init(1, 1), 11),
        Input(u32).fromCell(color),
        Sink{ .value = &live_out },
        Sink.write,
    );
    try std.testing.expect(h_live.isReactive());
    try std.testing.expectEqual(@as(u32, 0x112233), live_out);

    _ = try batch.setAndFlush(&g, color, 0x445566);
    try std.testing.expectEqual(@as(u32, 0x445566), live_out);
    const dirty = g.takeDirtySummary();
    try std.testing.expect(dirty.contains(.paint));
    try std.testing.expect(!dirty.contains(.layout));
}
