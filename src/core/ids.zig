//! Typed generational identifiers and stable keys.
const std = @import("std");
const hash = @import("../utils/hash.zig");

/// A slot plus generation handle. The generation changes when a slot is
/// reused, so a stale handle never resolves to a new owner.
pub fn Id(comptime Domain: type) type {
    return struct {
        slot: u32 = invalid_slot,
        generation: u32 = 0,

        const Self = @This();

        pub const DomainType = Domain;
        pub const invalid_slot = std.math.maxInt(u32);

        pub fn init(slot: u32, generation: u32) Self {
            std.debug.assert(slot != invalid_slot);
            return .{ .slot = slot, .generation = generation };
        }

        pub fn invalid() Self {
            return .{};
        }

        pub fn isValid(self: Self) bool {
            return self.slot != invalid_slot;
        }

        pub fn index(self: Self) ?u32 {
            return if (self.isValid()) self.slot else null;
        }

        pub fn eql(a: Self, b: Self) bool {
            return a.slot == b.slot and a.generation == b.generation;
        }
    };
}

/// A handle routed to one window. Routed actions outlive a single surface and
/// must be checked against the window namespace before dispatch.
pub fn Routed(comptime Domain: type) type {
    return struct {
        window: u16 = 0,
        id: Id(Domain) = .{},

        pub fn init(window: u16, id: Id(Domain)) @This() {
            return .{ .window = window, .id = id };
        }

        pub fn isValid(r: @This()) bool {
            return r.id.isValid();
        }
    };
}

pub const Namespace = u16;

/// A text key with a cached hash. The bytes are borrowed for the duration of
/// one build and must not be retained.
pub const TextKey = struct {
    bytes: []const u8,
    hash: u64,

    pub fn init(bytes: []const u8) TextKey {
        return .{ .bytes = bytes, .hash = hash.fnv1a64(bytes) };
    }

    pub fn eql(a: TextKey, b: TextKey) bool {
        return a.hash == b.hash and std.mem.eql(u8, a.bytes, b.bytes);
    }
};

/// Sibling identity under one parent: empty, a numeric item ID or a name.
pub const Key = union(enum) {
    none,
    index: u64,
    text: TextKey,

    pub fn item(value: u64) Key {
        return .{ .index = value };
    }

    pub fn name(bytes: []const u8) Key {
        return .{ .text = TextKey.init(bytes) };
    }

    pub fn eql(a: Key, b: Key) bool {
        return switch (a) {
            .none => b == .none,
            .index => |v| b == .index and b.index == v,
            .text => |v| b == .text and v.eql(b.text),
        };
    }

    pub fn hashOf(k: Key) u64 {
        return switch (k) {
            .none => 0,
            .index => |v| hash.combine(1, hash.mix64(v)),
            .text => |v| hash.combine(2, v.hash),
        };
    }
};

/// Monotonic identity source with wraparound to one, never zero.
pub const Generator = struct {
    next_value: u64 = 1,

    pub fn take(self: *Generator) u64 {
        const value = self.next_value;
        self.next_value +%= 1;
        if (self.next_value == 0) self.next_value = 1;
        return value;
    }
};

test "ids compare generation and slot" {
    const NodeId = Id(struct {});
    const a = NodeId.init(3, 1);
    try std.testing.expect(a.isValid());
    try std.testing.expect(a.eql(NodeId.init(3, 1)));
    try std.testing.expect(!a.eql(NodeId.init(3, 2)));
    try std.testing.expect(!a.eql(NodeId.init(4, 1)));
    try std.testing.expect(!NodeId.invalid().isValid());
    try std.testing.expectEqual(@as(?u32, null), NodeId.invalid().index());
}

test "keys distinguish namespaces and content" {
    try std.testing.expect(Key.item(4).eql(Key.item(4)));
    try std.testing.expect(!Key.item(4).eql(Key.item(5)));
    try std.testing.expect(Key.name("row").eql(Key.name("row")));
    try std.testing.expect(!Key.name("row").eql(Key.name("rows")));
    try std.testing.expect(!Key.name("4").eql(Key.item(4)));
    try std.testing.expect(Key.name("row").hashOf() != Key.name("rows").hashOf());
}

test "identity generator never returns zero" {
    var g: Generator = .{ .next_value = std.math.maxInt(u64) };
    try std.testing.expectEqual(std.math.maxInt(u64), g.take());
    try std.testing.expectEqual(@as(u64, 1), g.take());
    try std.testing.expectEqual(@as(u64, 2), g.take());
}
