//! Strongly-typed SPIR-V identifiers, struct layout metadata, and `std140` /
//! `std430` ABI verification helpers for pure-Zig GPU uniform buffers.
const std = @import("std");
const spec = @import("spec.zig");

/// Strongly-typed SPIR-V SSA `<id>` preventing accidental mixing of types,
/// functions, labels, variables, and extended instruction sets.
pub fn TypedId(comptime tag: u8) type {
    return enum(u32) {
        invalid = 0,
        _,

        pub const domain_tag = tag;

        pub fn raw(self: @This()) u32 {
            return @intFromEnum(self);
        }

        pub fn fromRaw(v: u32) @This() {
            return @enumFromInt(v);
        }

        pub fn isValid(self: @This()) bool {
            return @intFromEnum(self) != 0;
        }
    };
}

pub const Id = TypedId(0);
pub const TypeId = TypedId(1);
pub const ExtInstId = TypedId(2);
pub const FuncId = TypedId(3);
pub const LabelId = TypedId(4);
pub const VarId = TypedId(5);

pub const ReflectedBinding = struct {
    var_id: u32,
    set: u32 = 0,
    binding: u32 = 0,
    storage_class: spec.StorageClass,
    location: ?u32 = null,
    built_in: ?spec.BuiltIn = null,
    struct_size_bytes: u32 = 0,
};

pub const ReflectedEntry = struct {
    model: spec.ExecutionModel,
    func_id: u32,
    name: []const u8,
};

pub const ModuleReflection = struct {
    allocator: std.mem.Allocator,
    entries: std.ArrayList(ReflectedEntry) = .empty,
    bindings: std.ArrayList(ReflectedBinding) = .empty,
    version: u32 = 0,
    bound: u32 = 0,
    uses_glsl_std450: bool = false,

    pub fn init(allocator: std.mem.Allocator) ModuleReflection {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *ModuleReflection) void {
        for (self.entries.items) |e| self.allocator.free(e.name);
        self.entries.deinit(self.allocator);
        self.bindings.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn findBinding(self: *const ModuleReflection, set: u32, binding: u32) ?ReflectedBinding {
        for (self.bindings.items) |b| {
            if (b.set == set and b.binding == binding) return b;
        }
        return null;
    }
};

/// Verify at compile time that a Zig `extern struct` satisfies `std140` 16-byte
/// lane alignment and exact byte size before emitting GPU uniform descriptors.
pub fn assertStd140(comptime T: type, comptime expected_size: usize) void {
    comptime {
        if (@typeInfo(T) != .@"struct" or @typeInfo(T).@"struct".layout != .@"extern") {
            @compileError(@typeName(T) ++ " must be an extern struct for std140 GPU ABI");
        }
        if (@sizeOf(T) != expected_size) {
            @compileError(std.fmt.comptimePrint(
                "{s} size mismatch: expected {d}, got {d}",
                .{ @typeName(T), expected_size, @sizeOf(T) },
            ));
        }
        if (expected_size % 16 != 0) {
            @compileError(@typeName(T) ++ " std140 uniform block size must be a multiple of 16");
        }
    }
}

test "typed SPIR-V IDs and std140 compile-time check work cleanly" {
    const t: TypeId = .fromRaw(3);
    try std.testing.expect(t.isValid());
    try std.testing.expectEqual(@as(u32, 3), t.raw());
    const Block = extern struct { a: [4]f32, b: [4]f32 };
    comptime assertStd140(Block, 32);
}
