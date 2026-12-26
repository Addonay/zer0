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

/// ABI-stable 128-bit structural type fingerprint for boxed dynamic values,
/// keyed `remember`, and cross-`.so` HMR state migration. Holds zero pointers
/// into `.rodata` so values remain valid across `dlopen`/`dlclose`.
pub const TypeId = struct {
    hash_lo: u64,
    hash_hi: u64,

    const fnv_offset_a: u64 = 0xcbf29ce484222325;
    const fnv_prime_a: u64 = 0x100000001b3;
    const fnv_offset_b: u64 = 0x84222325cbf29ce4;
    const fnv_prime_b: u64 = 0x00000100000001b3;

    fn mixBytes(h: *u64, prime: u64, bytes: []const u8) void {
        for (bytes) |b| {
            h.* ^= b;
            h.* *%= prime;
        }
        h.* ^= 0xff;
        h.* *%= prime;
    }

    fn mixInt(h: *u64, prime: u64, val: u64) void {
        var v = val;
        for (0..8) |_| {
            h.* ^= (v & 0xff);
            h.* *%= prime;
            v >>= 8;
        }
    }

    fn hashType(comptime T: type, lo: *u64, hi: *u64, comptime depth: u8) void {
        @setEvalBranchQuota(50_000);
        const info = @typeInfo(T);
        mixInt(lo, fnv_prime_a, @as(u64, @intFromEnum(info)));
        mixInt(hi, fnv_prime_b, @as(u64, @intFromEnum(info)) ^ 0x5a);
        if (depth >= 8) {
            mixBytes(lo, fnv_prime_a, @typeName(T));
            mixBytes(hi, fnv_prime_b, @typeName(T));
            return;
        }
        switch (info) {
            .void, .bool, .null, .undefined, .noreturn, .comptime_int, .comptime_float, .type, .enum_literal => {},
            .int => |i| {
                mixInt(lo, fnv_prime_a, @intFromEnum(i.signedness));
                mixInt(lo, fnv_prime_a, i.bits);
                mixInt(hi, fnv_prime_b, (@as(u64, i.bits) << 2) | @intFromEnum(i.signedness));
            },
            .float => |f| {
                mixInt(lo, fnv_prime_a, f.bits);
                mixInt(hi, fnv_prime_b, f.bits ^ 0x33);
            },
            .optional => |o| hashType(o.child, lo, hi, depth + 1),
            .array => |a| {
                mixInt(lo, fnv_prime_a, a.len);
                mixInt(hi, fnv_prime_b, a.len);
                hashType(a.child, lo, hi, depth + 1);
            },
            .vector => |v| {
                mixInt(lo, fnv_prime_a, v.len);
                mixInt(hi, fnv_prime_b, v.len ^ 0x77);
                hashType(v.child, lo, hi, depth + 1);
            },
            .pointer => |p| {
                mixInt(lo, fnv_prime_a, @intFromEnum(p.size));
                mixInt(lo, fnv_prime_a, @intFromBool(p.attrs.@"const"));
                mixInt(hi, fnv_prime_b, (@as(u64, @intFromEnum(p.size)) << 1) | @intFromBool(p.attrs.@"const"));
                if (p.size == .one) {
                    // A reference, not part of the value's own layout. Following it
                    // would fingerprint everything reachable, e.g. a Cell's Graph.
                    mixBytes(lo, fnv_prime_a, @typeName(p.child));
                    mixBytes(hi, fnv_prime_b, @typeName(p.child));
                } else {
                    hashType(p.child, lo, hi, depth + 1);
                }
            },
            .@"struct" => |s| {
                mixInt(lo, fnv_prime_a, @sizeOf(T));
                mixInt(lo, fnv_prime_a, @alignOf(T));
                mixInt(lo, fnv_prime_a, @intFromEnum(s.layout));
                mixInt(hi, fnv_prime_b, s.field_names.len);
                // Type name distinguishes phantom-tagged structs (e.g. CellId vs MemoId)
                // while remaining identical across host & guest modules sharing `src/`.
                const tn = @typeName(T);
                mixBytes(lo, fnv_prime_a, tn);
                mixBytes(hi, fnv_prime_b, tn);
                inline for (s.field_names, s.field_types, s.field_attrs) |fname, F, attrs| {
                    mixBytes(lo, fnv_prime_a, fname);
                    mixBytes(hi, fnv_prime_b, fname);
                    if (!attrs.@"comptime") {
                        mixInt(lo, fnv_prime_a, @offsetOf(T, fname));
                    }
                    hashType(F, lo, hi, depth + 1);
                }
            },
            .@"union" => |u| {
                mixInt(lo, fnv_prime_a, @sizeOf(T));
                mixInt(lo, fnv_prime_a, @alignOf(T));
                mixInt(hi, fnv_prime_b, u.field_names.len);
                if (u.tag_type) |Tag| hashType(Tag, lo, hi, depth + 1);
                inline for (u.field_names, u.field_types) |fname, F| {
                    mixBytes(lo, fnv_prime_a, fname);
                    mixBytes(hi, fnv_prime_b, fname);
                    hashType(F, lo, hi, depth + 1);
                }
            },
            .@"enum" => |e| {
                hashType(e.tag_type, lo, hi, depth + 1);
                mixInt(lo, fnv_prime_a, e.field_names.len);
                mixInt(hi, fnv_prime_b, e.field_names.len);
                inline for (e.field_names, e.field_values) |fname, fval| {
                    mixBytes(lo, fnv_prime_a, fname);
                    mixInt(hi, fnv_prime_b, @as(u64, @truncate(@as(u128, @bitCast(@as(i128, fval))))));
                }
            },
            else => {
                const tn = @typeName(T);
                mixBytes(lo, fnv_prime_a, tn);
                mixBytes(hi, fnv_prime_b, tn);
            },
        }
    }

    pub fn of(comptime T: type) TypeId {
        return comptime blk: {
            var lo: u64 = fnv_offset_a;
            var hi: u64 = fnv_offset_b;
            hashType(T, &lo, &hi, 0);
            break :blk .{ .hash_lo = lo, .hash_hi = hi };
        };
    }

    pub fn eql(a: TypeId, b: TypeId) bool {
        return a.hash_lo == b.hash_lo and a.hash_hi == b.hash_hi;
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
