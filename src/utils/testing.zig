//! Helpers for zer0's own tests and for applications testing against zer0.
const std = @import("std");
const core_math = @import("../core/math.zig");

pub fn expectApproxEqAbs(expected: f32, actual: f32, tolerance: f32) !void {
    if (!std.math.approxEqAbs(f32, expected, actual, tolerance)) {
        std.debug.print("expected {d} +/- {d}, found {d}\n", .{ expected, tolerance, actual });
        return error.TestExpectedApproxEqAbs;
    }
}

pub fn expectApproxEqRel(expected: f32, actual: f32, tolerance: f32) !void {
    if (!std.math.approxEqRel(f32, expected, actual, tolerance)) {
        std.debug.print("expected {d} relatively, found {d}\n", .{ expected, actual });
        return error.TestExpectedApproxEqRel;
    }
}

pub fn expectWithinUlps(expected: f32, actual: f32, max_ulps: u32) !void {
    if (!core_math.approxEqUlps(expected, actual, max_ulps)) {
        std.debug.print("expected {d} within {d} ulps, found {d}\n", .{ expected, max_ulps, actual });
        return error.TestExpectedApproxEqUlps;
    }
}

/// Wraps another allocator and starts failing after a number of successful
/// allocations. Useful for injecting OutOfMemory at each acquisition point.
pub const FailingAllocator = struct {
    child: std.mem.Allocator,
    fail_after: usize,
    attempts: usize = 0,

    pub fn allocator(self: *FailingAllocator) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &vtable };
    }

    fn alloc(ptr: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *FailingAllocator = @ptrCast(@alignCast(ptr));
        const attempt = self.attempts;
        self.attempts += 1;
        if (attempt >= self.fail_after) return null;
        return self.child.rawAlloc(len, alignment, ret_addr);
    }

    fn resize(ptr: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *FailingAllocator = @ptrCast(@alignCast(ptr));
        return self.child.rawResize(memory, alignment, new_len, ret_addr);
    }

    fn remap(ptr: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *FailingAllocator = @ptrCast(@alignCast(ptr));
        return self.child.rawRemap(memory, alignment, new_len, ret_addr);
    }

    fn free(ptr: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *FailingAllocator = @ptrCast(@alignCast(ptr));
        self.child.rawFree(memory, alignment, ret_addr);
    }

    const vtable: std.mem.Allocator.VTable = .{
        .alloc = alloc,
        .resize = resize,
        .remap = remap,
        .free = free,
    };
};

test "approximation helpers" {
    try expectApproxEqAbs(1.0, 1.0001, 0.001);
    try expectApproxEqRel(100.0, 100.5, 0.01);
    try expectWithinUlps(1.0, 1.0 + std.math.floatEps(f32), 2);
    try std.testing.expectError(error.TestExpectedApproxEqAbs, expectApproxEqAbs(1.0, 2.0, 0.1));
}

test "failing allocator fails at the requested point" {
    var failing = FailingAllocator{ .child = std.testing.allocator, .fail_after = 1 };
    const allocator = failing.allocator();
    const first = try allocator.alloc(u8, 8);
    defer allocator.free(first);
    try std.testing.expectError(error.OutOfMemory, allocator.alloc(u8, 8));
    try std.testing.expectEqual(@as(usize, 2), failing.attempts);
}
