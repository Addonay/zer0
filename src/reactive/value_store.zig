//! Type-erased value storage with inline small-value optimization (up to 32
//! bytes, 8-byte aligned), explicit type-ID checking, and typed destructors.
const std = @import("std");
const ids = @import("ids.zig");
const equality = @import("equality.zig");

pub const inline_size: usize = 32;
pub const inline_align: usize = 8;

/// Erased value slot holding either inline bytes or a heap allocation.
pub const Box = struct {
    type_id: ids.TypeId,
    policy: equality.ErasedPolicy,
    is_inline: bool,
    storage: union {
        inline_bytes: [inline_size]u8 align(inline_align),
        heap_ptr: *anyopaque,
    },
    destroy_fn: ?*const fn (std.mem.Allocator, *anyopaque) void,
    deinit_value_fn: ?*const fn (*anyopaque) void,
    size: usize,
    alignment: std.mem.Alignment,

    pub fn fitsInline(comptime T: type) bool {
        return @sizeOf(T) <= inline_size and @alignOf(T) <= inline_align;
    }

    pub fn init(
        comptime T: type,
        allocator: std.mem.Allocator,
        value: T,
        policy: equality.ErasedPolicy,
    ) !Box {
        const value_deinit: ?*const fn (*anyopaque) void = if (comptime hasPublicDeinit(T))
            struct {
                fn run(ptr: *anyopaque) void {
                    const typed: *T = @ptrCast(@alignCast(ptr));
                    typed.deinit();
                }
            }.run
        else
            null;

        if (comptime @sizeOf(T) == 0) {
            return .{
                .type_id = ids.TypeId.of(T),
                .policy = policy,
                .is_inline = true,
                .storage = .{ .inline_bytes = @splat(0) },
                .destroy_fn = null,
                .deinit_value_fn = value_deinit,
                .size = 0,
                .alignment = std.mem.Alignment.fromByteUnits(@alignOf(T)),
            };
        }

        if (comptime fitsInline(T)) {
            var bytes: [inline_size]u8 align(inline_align) = @splat(0);
            const dst: *T = @ptrCast(@alignCast(&bytes));
            dst.* = value;
            return .{
                .type_id = ids.TypeId.of(T),
                .policy = policy,
                .is_inline = true,
                .storage = .{ .inline_bytes = bytes },
                .destroy_fn = null,
                .deinit_value_fn = value_deinit,
                .size = @sizeOf(T),
                .alignment = std.mem.Alignment.fromByteUnits(@alignOf(T)),
            };
        }

        const ptr = try allocator.create(T);
        ptr.* = value;
        return .{
            .type_id = ids.TypeId.of(T),
            .policy = policy,
            .is_inline = false,
            .storage = .{ .heap_ptr = ptr },
            .destroy_fn = struct {
                fn destroy(alloc: std.mem.Allocator, raw: *anyopaque) void {
                    const typed: *T = @ptrCast(@alignCast(raw));
                    alloc.destroy(typed);
                }
            }.destroy,
            .deinit_value_fn = value_deinit,
            .size = @sizeOf(T),
            .alignment = std.mem.Alignment.fromByteUnits(@alignOf(T)),
        };
    }

    pub fn rawPtr(self: *Box) *anyopaque {
        if (self.is_inline) return @ptrCast(&self.storage.inline_bytes);
        return self.storage.heap_ptr;
    }

    pub fn rawConstPtr(self: *const Box) *const anyopaque {
        if (self.is_inline) return @ptrCast(&self.storage.inline_bytes);
        return self.storage.heap_ptr;
    }

    pub fn asPtr(self: *Box, comptime T: type) ?*T {
        if (!self.type_id.eql(ids.TypeId.of(T))) return null;
        return @ptrCast(@alignCast(self.rawPtr()));
    }

    pub fn asConstPtr(self: *const Box, comptime T: type) ?*const T {
        if (!self.type_id.eql(ids.TypeId.of(T))) return null;
        return @ptrCast(@alignCast(self.rawConstPtr()));
    }

    /// Replace stored value after verifying type equality and policy equality.
    /// Returns `true` when the new value differed from the stored value.
    pub fn replace(self: *Box, allocator: std.mem.Allocator, comptime T: type, value: T) !bool {
        if (!self.type_id.eql(ids.TypeId.of(T))) return error.TypeMismatch;
        var candidate = value;
        if (!self.policy.isValid(&candidate)) return error.NonFiniteValue;
        const current = self.asPtr(T).?;
        if (self.policy.eql(current, &candidate)) return false;
        _ = allocator;
        if (self.deinit_value_fn) |deinit_fn| deinit_fn(current);
        current.* = candidate;
        return true;
    }

    /// Replace with an already-boxed candidate transferring ownership.
    /// Caller destroys the losing box.
    pub fn swapIfChanged(self: *Box, candidate: *Box) error{ TypeMismatch, NonFiniteValue }!bool {
        if (!self.type_id.eql(candidate.type_id)) return error.TypeMismatch;
        if (!self.policy.isValid(candidate.rawConstPtr())) return error.NonFiniteValue;
        if (self.policy.eql(self.rawConstPtr(), candidate.rawConstPtr())) return false;
        const old_inline = self.is_inline;
        const old_storage = self.storage;
        self.is_inline = candidate.is_inline;
        self.storage = candidate.storage;
        candidate.is_inline = old_inline;
        candidate.storage = old_storage;
        return true;
    }

    /// Clone a value of known type `T` into a new `Box`.
    pub fn cloneAs(self: *const Box, allocator: std.mem.Allocator, comptime T: type) !Box {
        const ptr = self.asConstPtr(T) orelse return error.TypeMismatch;
        return Box.init(T, allocator, ptr.*, self.policy);
    }

    pub fn deinit(self: *Box, allocator: std.mem.Allocator) void {
        if (self.deinit_value_fn) |deinit_fn| {
            deinit_fn(self.rawPtr());
        }
        if (!self.is_inline) {
            if (self.destroy_fn) |destroy_fn| {
                destroy_fn(allocator, self.storage.heap_ptr);
            }
        }
        self.* = undefined;
    }
};

fn hasPublicDeinit(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .@"struct", .@"union", .@"enum" => blk: {
            if (!@hasDecl(T, "deinit")) break :blk false;
            const Fn = @TypeOf(T.deinit);
            const info = @typeInfo(Fn);
            if (info != .@"fn") break :blk false;
            break :blk info.@"fn".param_types.len == 1;
        },
        else => false,
    };
}

test "box stores small values inline and large values on heap" {
    var small = try Box.init(u64, std.testing.allocator, 42, equality.defaultPolicy(u64));
    defer small.deinit(std.testing.allocator);
    try std.testing.expect(small.is_inline);
    try std.testing.expectEqual(@as(u64, 42), small.asConstPtr(u64).?.*);
    try std.testing.expect(small.asConstPtr(i64) == null);
    try std.testing.expect(!(try small.replace(std.testing.allocator, u64, 42)));
    try std.testing.expect(try small.replace(std.testing.allocator, u64, 99));
    try std.testing.expectEqual(@as(u64, 99), small.asConstPtr(u64).?.*);

    const Big = struct { data: [64]u8 };
    var big_val: Big = .{ .data = @splat(7) };
    var big = try Box.init(Big, std.testing.allocator, big_val, equality.defaultPolicy(Big));
    defer big.deinit(std.testing.allocator);
    try std.testing.expect(!big.is_inline);
    big_val.data[3] = 9;
    try std.testing.expect(try big.replace(std.testing.allocator, Big, big_val));
    try std.testing.expectEqual(@as(u8, 9), big.asConstPtr(Big).?.data[3]);
}

test "box invokes public deinit on replacement and teardown" {
    const Tracked = struct {
        drops: *usize,
        id: u32,
        pub fn deinit(self: *@This()) void {
            self.drops.* += 1;
        }
    };
    var drops: usize = 0;
    var box = try Box.init(Tracked, std.testing.allocator, .{ .drops = &drops, .id = 1 }, equality.defaultPolicy(Tracked));
    try std.testing.expect(try box.replace(std.testing.allocator, Tracked, .{ .drops = &drops, .id = 2 }));
    try std.testing.expectEqual(@as(usize, 1), drops);
    box.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 2), drops);
}
