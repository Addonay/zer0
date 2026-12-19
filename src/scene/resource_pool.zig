//! Transient GPU image descriptor, format sizing, and disjoint-lifetime
//! whole-texture aliasing allocator with peak concurrent byte reporting and
//! force-no-reuse oracle mode (spec/14-graph.md, spec/45-render-plan.md).
const std = @import("std");
const errors = @import("errors.zig");

pub const PixelFormat = enum(u8) {
    rgba8_unorm,
    rgba8_srgb,
    rgba16_float,
    r8_unorm,
    depth24_stencil8,

    pub fn bytesPerPixel(self: PixelFormat) usize {
        return switch (self) {
            .rgba8_unorm, .rgba8_srgb, .depth24_stencil8 => 4,
            .rgba16_float => 8,
            .r8_unorm => 1,
        };
    }
};

pub const ImageDesc = struct {
    width: u32,
    height: u32,
    format: PixelFormat,
    sample_count: u8 = 1,
    is_history: bool = false,
    is_swapchain: bool = false,

    pub fn validate(self: ImageDesc) errors.Error!void {
        if (self.width == 0 or self.height == 0) return error.InvalidExtent;
        if (self.sample_count == 0) return error.InvalidParameters;
    }

    pub fn byteSize(self: ImageDesc) errors.Error!usize {
        try self.validate();
        const px = std.math.mul(usize, self.width, self.height) catch return error.Overflow;
        const with_samples = std.math.mul(usize, px, self.sample_count) catch return error.Overflow;
        return std.math.mul(usize, with_samples, self.format.bytesPerPixel()) catch return error.Overflow;
    }

    pub fn compatibleWith(self: ImageDesc, other: ImageDesc) bool {
        return self.width == other.width and
            self.height == other.height and
            self.format == other.format and
            self.sample_count == other.sample_count and
            !self.is_history and !other.is_history and
            !self.is_swapchain and !other.is_swapchain;
    }
};

pub const Lifetime = struct {
    first_pass: usize,
    last_pass: usize,

    /// Disjoint only when one finishes strictly before the next begins (no aliasing inside a logical pass!).
    pub fn overlaps(a: Lifetime, b: Lifetime) bool {
        return a.first_pass <= b.last_pass and b.first_pass <= a.last_pass;
    }
};

pub const PhysicalSlot = struct {
    id: u32,
    desc: ImageDesc,
    bytes: usize,
    active_lifetimes: std.ArrayList(Lifetime) = .empty,

    fn deinit(self: *PhysicalSlot, allocator: std.mem.Allocator) void {
        self.active_lifetimes.deinit(allocator);
    }
};

pub const AliasingAllocator = struct {
    allocator: std.mem.Allocator,
    slots: std.ArrayList(PhysicalSlot) = .empty,
    disable_reuse: bool = false,
    total_physical_bytes: usize = 0,
    reuse_count: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, disable_reuse: bool) AliasingAllocator {
        return .{ .allocator = allocator, .disable_reuse = disable_reuse };
    }

    pub fn deinit(self: *AliasingAllocator) void {
        for (self.slots.items) |*s| s.deinit(self.allocator);
        self.slots.deinit(self.allocator);
        self.* = undefined;
    }

    /// Assign a physical allocation ID for `(desc, lifetime)` reusing only
    /// compatible slots with strictly disjoint lifetimes.
    pub fn allocate(self: *AliasingAllocator, desc: ImageDesc, lifetime: Lifetime) errors.Error!u32 {
        const bytes = try desc.byteSize();
        if (!self.disable_reuse and !desc.is_history and !desc.is_swapchain) {
            for (self.slots.items) |*slot| {
                if (!slot.desc.compatibleWith(desc)) continue;
                var conflict = false;
                for (slot.active_lifetimes.items) |lt| {
                    if (lt.overlaps(lifetime)) {
                        conflict = true;
                        break;
                    }
                }
                if (!conflict) {
                    try slot.active_lifetimes.append(self.allocator, lifetime);
                    self.reuse_count += 1;
                    return slot.id;
                }
            }
        }
        const id: u32 = @intCast(self.slots.items.len);
        var slot: PhysicalSlot = .{
            .id = id,
            .desc = desc,
            .bytes = bytes,
        };
        errdefer slot.deinit(self.allocator);
        try slot.active_lifetimes.append(self.allocator, lifetime);
        try self.slots.append(self.allocator, slot);
        self.total_physical_bytes += bytes;
        return id;
    }
};

test "aliasing allocator reuses disjoint compatible blur targets and obeys force-no-reuse" {
    const half: ImageDesc = .{ .width = 408, .height = 168, .format = .rgba16_float };
    try std.testing.expectEqual(@as(usize, 548_352), try half.byteSize());

    // C lives [3, 4], D lives [4, 5], E lives [5, 6] -> C and E share slot 0!
    var pool = AliasingAllocator.init(std.testing.allocator, false);
    defer pool.deinit();
    const c_id = try pool.allocate(half, .{ .first_pass = 3, .last_pass = 4 });
    const d_id = try pool.allocate(half, .{ .first_pass = 4, .last_pass = 5 });
    const e_id = try pool.allocate(half, .{ .first_pass = 5, .last_pass = 6 });
    try std.testing.expect(c_id != d_id);
    try std.testing.expectEqual(c_id, e_id);
    try std.testing.expectEqual(@as(usize, 1_096_704), pool.total_physical_bytes);
    try std.testing.expectEqual(@as(u64, 1), pool.reuse_count);

    // Reference oracle mode disables reuse -> 3 distinct allocations.
    var no_reuse = AliasingAllocator.init(std.testing.allocator, true);
    defer no_reuse.deinit();
    _ = try no_reuse.allocate(half, .{ .first_pass = 3, .last_pass = 4 });
    _ = try no_reuse.allocate(half, .{ .first_pass = 4, .last_pass = 5 });
    _ = try no_reuse.allocate(half, .{ .first_pass = 5, .last_pass = 6 });
    try std.testing.expectEqual(@as(usize, 1_645_056), no_reuse.total_physical_bytes);
}
