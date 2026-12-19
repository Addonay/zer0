//! Strongly-typed generational handles and versioning primitives for the
//! reactive graph. Reuses `core.ids` and `core.version` so handles are
//! distinct across domains at compile time.
const std = @import("std");
const core = @import("../core/root.zig");

pub const NodeKind = enum(u8) {
    cell,
    memo,
    effect,
    binding,
    external,
    resource,
};

pub const NodeState = enum(u8) {
    /// Output is confirmed current with respect to all committed producers.
    clean,
    /// A producer may have changed; validate producers before recomputing.
    check,
    /// A direct producer changed or node has never been evaluated.
    dirty,
    /// Currently on the active evaluation stack (cycle detection).
    evaluating,
    /// Logically disposed; slot generation has been invalidated or retired.
    disposed,
};

pub const NodeId = core.ids.Id(struct { _tag: u8 = 0 });
pub const CellId = core.ids.Id(struct { _tag: u8 = 1 });
pub const MemoId = core.ids.Id(struct { _tag: u8 = 2 });
pub const EffectId = core.ids.Id(struct { _tag: u8 = 3 });
pub const ScopeId = core.ids.Id(struct { _tag: u8 = 4 });
pub const BindingId = core.ids.Id(struct { _tag: u8 = 5 });
pub const ExternalId = core.ids.Id(struct { _tag: u8 = 6 });
pub const ResourceId = core.ids.Id(struct { _tag: u8 = 7 });
pub const PropertyId = u32;
pub const TargetId = core.ids.Id(struct { _tag: u8 = 8 });
pub const RequestId = u64;
pub const Revision = core.version.Version;
pub const Generation = core.version.Generation;
pub const Stamp = core.version.Stamp;
pub const Key = core.ids.Key;
pub const Namespace = core.ids.Namespace;

/// Internal handle pair stored inside dependency edges.
pub const NodeRef = struct {
    slot: u32,
    generation: u32,

    pub fn fromId(id: NodeId) NodeRef {
        return .{ .slot = id.slot, .generation = id.generation };
    }

    pub fn toId(self: NodeRef) NodeId {
        return .{ .slot = self.slot, .generation = self.generation };
    }

    pub fn eql(a: NodeRef, b: NodeRef) bool {
        return a.slot == b.slot and a.generation == b.generation;
    }
};

/// Convert any typed reactive handle back into a raw `NodeId` for graph ops.
pub fn toNodeId(handle: anytype) NodeId {
    return .{ .slot = handle.slot, .generation = handle.generation };
}

/// Convert a raw `NodeId` into a typed handle domain. Caller verifies `NodeKind`.
pub fn castNodeId(comptime Handle: type, node: NodeId) Handle {
    return .{ .slot = node.slot, .generation = node.generation };
}

/// Unique runtime type descriptor for boxed dynamic values and keyed `remember`.
pub const TypeId = struct {
    name: []const u8,
    marker: *const u8,

    pub fn of(comptime T: type) TypeId {
        const Holder = struct {
            // Mutable static storage prevents identical-code folding across types.
            var marker: u8 = 0;
        };
        return .{
            .name = @typeName(T),
            .marker = &Holder.marker,
        };
    }

    pub fn eql(a: TypeId, b: TypeId) bool {
        return a.marker == b.marker and std.mem.eql(u8, a.name, b.name);
    }
};

/// Recorded producer read with the revision observed during evaluation.
pub const ReadEntry = struct {
    producer: NodeId,
    observed_rev: u64,
};

test "typed reactive handles preserve domain separation and conversions" {
    const c = CellId.init(4, 2);
    const n = toNodeId(c);
    try std.testing.expectEqual(@as(u32, 4), n.slot);
    try std.testing.expectEqual(@as(u32, 2), n.generation);
    try std.testing.expect(c.eql(castNodeId(CellId, n)));
}

test "type ids distinguish different types and match identical ones" {
    const a = TypeId.of(i64);
    const b = TypeId.of(i64);
    const c = TypeId.of(u64);
    const d = TypeId.of(struct { x: i64 });
    try std.testing.expect(a.eql(b));
    try std.testing.expect(!a.eql(c));
    try std.testing.expect(!a.eql(d));
}
