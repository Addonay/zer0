//! Equality policies for reactive cells and memos per spec/40-reactivity.md.
//! Never uses raw-byte comparison on padded Zig structs, canonicalizes signed
//! zero for floats, validates nonfinite floats when requested, and supports
//! custom transitive comparators.
const std = @import("std");

pub const Error = error{NonFiniteValue};

/// Type-erased equality comparison between two pointers to values of the same `T`.
pub const ErasedEqFn = *const fn (a: *const anyopaque, b: *const anyopaque) bool;

/// Type-erased validator invoked before accepting a newly written/computed value.
pub const ErasedValidateFn = *const fn (ptr: *const anyopaque) bool;

/// Compiled equality policy stored per reactive node.
pub const ErasedPolicy = struct {
    eql_fn: ErasedEqFn,
    validate_fn: ?ErasedValidateFn = null,

    pub fn eql(self: ErasedPolicy, a: *const anyopaque, b: *const anyopaque) bool {
        return self.eql_fn(a, b);
    }

    pub fn isValid(self: ErasedPolicy, ptr: *const anyopaque) bool {
        const validate = self.validate_fn orelse return true;
        return validate(ptr);
    }
};

/// Canonicalize `-0.0` to `+0.0` so canonical keys and value equality match.
pub fn canonicalFloat(comptime F: type, value: F) F {
    return if (value == 0) @as(F, 0) else value;
}

/// Recursive field-by-field equality that avoids reading struct padding bytes,
/// normalizes signed zero, and compares `[]const u8` slices by byte content.
pub fn valueEql(comptime T: type, a: T, b: T) bool {
    return switch (@typeInfo(T)) {
        .void => true,
        .bool, .@"enum", .int, .comptime_int, .null => a == b,
        .float, .comptime_float => {
            if (std.math.isNan(a) and std.math.isNan(b)) return true;
            return canonicalFloat(T, a) == canonicalFloat(T, b);
        },
        .optional => {
            if (a == null and b == null) return true;
            if (a == null or b == null) return false;
            return valueEql(@typeInfo(T).optional.child, a.?, b.?);
        },
        .array => |info| {
            for (a, b) |lhs, rhs| {
                if (!valueEql(info.child, lhs, rhs)) return false;
            }
            return true;
        },
        .vector => |info| {
            const arr_a: [info.len]info.child = a;
            const arr_b: [info.len]info.child = b;
            for (arr_a, arr_b) |lhs, rhs| {
                if (!valueEql(info.child, lhs, rhs)) return false;
            }
            return true;
        },
        .pointer => |info| switch (info.size) {
            .slice => {
                if (info.attrs.@"const" and info.child == u8) {
                    return std.mem.eql(u8, a, b);
                }
                if (info.attrs.@"const") {
                    if (a.len != b.len) return false;
                    for (a, b) |lhs, rhs| {
                        if (!valueEql(info.child, lhs, rhs)) return false;
                    }
                    return true;
                }
                // Mutable buffer pointer is never its own version.
                return false;
            },
            .one => a == b,
            else => a == b,
        },
        .@"struct" => |info| {
            inline for (info.field_names, info.field_types) |name, F| {
                if (!valueEql(F, @field(a, name), @field(b, name))) {
                    return false;
                }
            }
            return true;
        },
        .@"union" => |info| {
            const Tag = info.tag_type orelse @compileError("untagged unions require a custom equality policy");
            const tag_a: Tag = a;
            const tag_b: Tag = b;
            if (tag_a != tag_b) return false;
            inline for (info.field_names, info.field_types) |name, F| {
                if (tag_a == @field(Tag, name)) {
                    return valueEql(F, @field(a, name), @field(b, name));
                }
            }
            return true;
        },
        else => std.meta.eql(a, b),
    };
}

/// Recursively verify that all floating-point fields inside `value` are finite.
pub fn isFiniteValue(comptime T: type, value: T) bool {
    return switch (@typeInfo(T)) {
        .float => std.math.isFinite(value),
        .optional => if (value) |inner| isFiniteValue(@typeInfo(T).optional.child, inner) else true,
        .array => |info| {
            for (value) |item| {
                if (!isFiniteValue(info.child, item)) return false;
            }
            return true;
        },
        .@"struct" => |info| {
            inline for (info.field_names, info.field_types) |name, F| {
                if (!isFiniteValue(F, @field(value, name))) return false;
            }
            return true;
        },
        .@"union" => |info| {
            const Tag = info.tag_type orelse return true;
            const tag: Tag = value;
            inline for (info.field_names, info.field_types) |name, F| {
                if (tag == @field(Tag, name)) {
                    return isFiniteValue(F, @field(value, name));
                }
            }
            return true;
        },
        else => true,
    };
}

/// Build the default erased equality policy for `T`.
pub fn defaultPolicy(comptime T: type) ErasedPolicy {
    return .{
        .eql_fn = struct {
            fn eq(a: *const anyopaque, b: *const anyopaque) bool {
                const lhs: *const T = @ptrCast(@alignCast(a));
                const rhs: *const T = @ptrCast(@alignCast(b));
                return valueEql(T, lhs.*, rhs.*);
            }
        }.eq,
    };
}

/// Equality policy that also rejects NaN and Inf values on write/compute.
pub fn finitePolicy(comptime T: type) ErasedPolicy {
    return .{
        .eql_fn = defaultPolicy(T).eql_fn,
        .validate_fn = struct {
            fn valid(ptr: *const anyopaque) bool {
                const val: *const T = @ptrCast(@alignCast(ptr));
                return isFiniteValue(T, val.*);
            }
        }.valid,
    };
}

/// Equality policy that always reports unequal, forcing downstream updates.
pub fn alwaysChangedPolicy() ErasedPolicy {
    return .{
        .eql_fn = struct {
            fn eq(_: *const anyopaque, _: *const anyopaque) bool {
                return false;
            }
        }.eq,
    };
}

/// Build an erased policy from a caller-supplied comparator `fn (T, T) bool`.
pub fn customPolicy(comptime T: type, comptime eql_fn: fn (T, T) bool) ErasedPolicy {
    return .{
        .eql_fn = struct {
            fn eq(a: *const anyopaque, b: *const anyopaque) bool {
                const lhs: *const T = @ptrCast(@alignCast(a));
                const rhs: *const T = @ptrCast(@alignCast(b));
                return eql_fn(lhs.*, rhs.*);
            }
        }.eq,
    };
}

/// Exact fixed-point/integer byte comparison for business currency amounts.
pub fn fixedPointPolicy(comptime T: type) ErasedPolicy {
    comptime {
        if (@typeInfo(T) != .int and @typeInfo(T) != .@"struct") {
            @compileError("fixedPointPolicy expects an integer or fixed-point struct");
        }
    }
    return defaultPolicy(T);
}

test "value equality normalizes signed zero and ignores struct padding" {
    const Padded = struct { a: u8, b: u64, c: f32 };
    var x: Padded = undefined;
    var y: Padded = undefined;
    @memset(std.mem.asBytes(&x), 0xaa);
    @memset(std.mem.asBytes(&y), 0x55);
    x.a = 1;
    x.b = 9;
    x.c = -0.0;
    y.a = 1;
    y.b = 9;
    y.c = 0.0;
    try std.testing.expect(valueEql(Padded, x, y));

    const p = defaultPolicy(Padded);
    try std.testing.expect(p.eql(&x, &y));
}

test "string equality compares bytes and mutable buffers never self-equal" {
    var b1 = [_]u8{ 'h', 'i' };
    var b2 = [_]u8{ 'h', 'i' };
    const s1: []const u8 = &b1;
    const s2: []const u8 = &b2;
    try std.testing.expect(valueEql([]const u8, s1, s2));

    const m1: []u8 = &b1;
    const m2: []u8 = &b1;
    try std.testing.expect(!valueEql([]u8, m1, m2));
}

test "finite policy rejects NaN and Inf inside nested structs" {
    const Vec = struct { x: f32, y: f32 };
    const policy = finitePolicy(Vec);
    const ok: Vec = .{ .x = 1.0, .y = -2.5 };
    const nan: Vec = .{ .x = std.math.nan(f32), .y = 0 };
    const inf: Vec = .{ .x = 0, .y = std.math.inf(f32) };
    try std.testing.expect(policy.isValid(&ok));
    try std.testing.expect(!policy.isValid(&nan));
    try std.testing.expect(!policy.isValid(&inf));
}
