//! Generational dense slot storage (`DenseSlotMap`) and side-table storage
//! (`SecondaryMap`) matching spec/53-internals.md. Dense values stay packed for
//! cache-friendly traversal while external handles remain generation-checked.
const std = @import("std");
const ids = @import("../core/ids.zig");

/// Generational store backed by swap-removed dense arrays.
/// Both `slot_to_dense` and `dense_to_slot` compose to identity for every live
/// entry; `verifyInvariants` checks this contract in tests and debug tooling.
pub fn DenseSlotMap(comptime T: type) type {
    return struct {
        allocator: std.mem.Allocator,
        slots: std.ArrayList(Slot) = .empty,
        dense: std.ArrayList(T) = .empty,
        dense_to_slot: std.ArrayList(u32) = .empty,
        free_head: u32 = none,

        const Self = @This();
        pub const Handle = ids.Id(Self);
        pub const none = std.math.maxInt(u32);

        const Slot = struct {
            generation: u32 = 1,
            /// Dense index when occupied, or next free slot index when vacant.
            index: u32 = none,
            occupied: bool = false,
        };

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        pub fn deinit(self: *Self) void {
            self.slots.deinit(self.allocator);
            self.dense.deinit(self.allocator);
            self.dense_to_slot.deinit(self.allocator);
            self.* = undefined;
        }

        pub fn count(self: *const Self) usize {
            return self.dense.items.len;
        }

        pub fn isEmpty(self: *const Self) bool {
            return self.dense.items.len == 0;
        }

        pub fn items(self: *Self) []T {
            return self.dense.items;
        }

        pub fn constItems(self: *const Self) []const T {
            return self.dense.items;
        }

        pub fn handleAtDense(self: *const Self, dense_index: usize) Handle {
            const slot_idx = self.dense_to_slot.items[dense_index];
            return .{ .slot = slot_idx, .generation = self.slots.items[slot_idx].generation };
        }

        pub fn insert(self: *Self, value: T) !Handle {
            try self.dense.ensureUnusedCapacity(self.allocator, 1);
            try self.dense_to_slot.ensureUnusedCapacity(self.allocator, 1);

            const slot_idx: u32 = blk: {
                if (self.free_head != none) {
                    const reused = self.free_head;
                    self.free_head = self.slots.items[reused].index;
                    break :blk reused;
                }
                if (self.slots.items.len >= Handle.invalid_slot) return error.OutOfMemory;
                try self.slots.append(self.allocator, .{});
                break :blk @intCast(self.slots.items.len - 1);
            };

            const dense_idx: u32 = @intCast(self.dense.items.len);
            self.dense.appendAssumeCapacity(value);
            self.dense_to_slot.appendAssumeCapacity(slot_idx);
            const slot = &self.slots.items[slot_idx];
            slot.index = dense_idx;
            slot.occupied = true;
            return .{ .slot = slot_idx, .generation = slot.generation };
        }

        fn resolveSlot(self: *const Self, handle: Handle) ?*const Slot {
            if (!handle.isValid() or handle.slot >= self.slots.items.len) return null;
            const slot = &self.slots.items[handle.slot];
            if (!slot.occupied or slot.generation != handle.generation) return null;
            return slot;
        }

        pub fn contains(self: *const Self, handle: Handle) bool {
            return self.resolveSlot(handle) != null;
        }

        pub fn get(self: *Self, handle: Handle) ?*T {
            const slot = self.resolveSlot(handle) orelse return null;
            return &self.dense.items[slot.index];
        }

        pub fn getConst(self: *const Self, handle: Handle) ?*const T {
            const slot = self.resolveSlot(handle) orelse return null;
            return &self.dense.items[slot.index];
        }

        pub fn remove(self: *Self, handle: Handle) ?T {
            if (!handle.isValid() or handle.slot >= self.slots.items.len) return null;
            const slot = &self.slots.items[handle.slot];
            if (!slot.occupied or slot.generation != handle.generation) return null;

            const dense_idx = slot.index;
            const last_dense = self.dense.items.len - 1;
            const removed = self.dense.items[dense_idx];

            if (dense_idx != last_dense) {
                const moved_slot = self.dense_to_slot.items[last_dense];
                self.dense.items[dense_idx] = self.dense.items[last_dense];
                self.dense_to_slot.items[dense_idx] = moved_slot;
                self.slots.items[moved_slot].index = dense_idx;
            }
            _ = self.dense.pop();
            _ = self.dense_to_slot.pop();

            slot.occupied = false;
            if (slot.generation == std.math.maxInt(u32)) {
                // Retire instead of wrapping into an aliasing generation.
                slot.index = none;
            } else {
                slot.generation += 1;
                slot.index = self.free_head;
                self.free_head = handle.slot;
            }
            return removed;
        }

        pub fn clearRetainingCapacity(self: *Self) void {
            self.dense.clearRetainingCapacity();
            self.dense_to_slot.clearRetainingCapacity();
            self.free_head = none;
            var i = self.slots.items.len;
            while (i > 0) {
                i -= 1;
                const slot = &self.slots.items[i];
                if (slot.occupied) {
                    slot.occupied = false;
                    if (slot.generation == std.math.maxInt(u32)) {
                        slot.index = none;
                        continue;
                    }
                    slot.generation += 1;
                } else if (slot.generation == std.math.maxInt(u32)) {
                    slot.index = none;
                    continue;
                }
                slot.index = self.free_head;
                self.free_head = @intCast(i);
            }
        }

        /// Assert that `slot_to_dense` and `dense_to_slot` compose to identity.
        pub fn verifyInvariants(self: *const Self) void {
            std.debug.assert(self.dense.items.len == self.dense_to_slot.items.len);
            var occupied_count: usize = 0;
            for (self.dense_to_slot.items, 0..) |slot_idx, dense_idx| {
                std.debug.assert(slot_idx < self.slots.items.len);
                const slot = self.slots.items[slot_idx];
                std.debug.assert(slot.occupied);
                std.debug.assert(slot.index == dense_idx);
            }
            for (self.slots.items, 0..) |slot, slot_idx| {
                if (slot.occupied) {
                    occupied_count += 1;
                    std.debug.assert(slot.index < self.dense_to_slot.items.len);
                    std.debug.assert(self.dense_to_slot.items[slot.index] == slot_idx);
                }
            }
            std.debug.assert(occupied_count == self.dense.items.len);
        }
    };
}

/// Cold side table indexed by a generational `ids.Id(Domain)` handle.
/// Keeps optional per-node metadata (debug names, diagnostics, payloads) out
/// of hot records while preserving generation checks.
pub fn SecondaryMap(comptime Handle: type, comptime V: type) type {
    return struct {
        allocator: std.mem.Allocator,
        entries: std.ArrayList(Entry) = .empty,
        len: usize = 0,

        const Self = @This();
        const Entry = struct {
            generation: u32 = 0,
            value: V = undefined,
        };

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        pub fn deinit(self: *Self) void {
            self.entries.deinit(self.allocator);
            self.* = undefined;
        }

        pub fn count(self: *const Self) usize {
            return self.len;
        }

        pub fn insert(self: *Self, handle: Handle, value: V) !?V {
            if (!handle.isValid()) return error.InvalidHandle;
            const needed: usize = @as(usize, handle.slot) + 1;
            if (self.entries.items.len < needed) {
                const old_len = self.entries.items.len;
                try self.entries.resize(self.allocator, needed);
                for (self.entries.items[old_len..]) |*slot| slot.* = .{};
            }
            const entry = &self.entries.items[handle.slot];
            if (entry.generation == 0) {
                self.len += 1;
                entry.* = .{ .generation = handle.generation, .value = value };
                return null;
            }
            const old = if (entry.generation == handle.generation) entry.value else null;
            entry.* = .{ .generation = handle.generation, .value = value };
            return old;
        }

        pub fn get(self: *Self, handle: Handle) ?*V {
            if (!handle.isValid() or handle.slot >= self.entries.items.len) return null;
            const entry = &self.entries.items[handle.slot];
            if (entry.generation != handle.generation or entry.generation == 0) return null;
            return &entry.value;
        }

        pub fn getConst(self: *const Self, handle: Handle) ?*const V {
            if (!handle.isValid() or handle.slot >= self.entries.items.len) return null;
            const entry = &self.entries.items[handle.slot];
            if (entry.generation != handle.generation or entry.generation == 0) return null;
            return &entry.value;
        }

        pub fn remove(self: *Self, handle: Handle) ?V {
            if (!handle.isValid() or handle.slot >= self.entries.items.len) return null;
            const entry = &self.entries.items[handle.slot];
            if (entry.generation != handle.generation or entry.generation == 0) return null;
            const value = entry.value;
            entry.generation = 0;
            entry.value = undefined;
            self.len -= 1;
            return value;
        }

        pub fn clearRetainingCapacity(self: *Self) void {
            for (self.entries.items) |*entry| {
                entry.generation = 0;
                entry.value = undefined;
            }
            self.len = 0;
        }
    };
}

test "dense slot map handles swap-remove edge cases and invariants" {
    var map = DenseSlotMap(u32).init(std.testing.allocator);
    defer map.deinit();

    const a = try map.insert(10);
    const b = try map.insert(20);
    const c = try map.insert(30);
    map.verifyInvariants();

    // Remove first slot.
    try std.testing.expectEqual(@as(?u32, 10), map.remove(a));
    try std.testing.expect(map.get(a) == null);
    try std.testing.expectEqual(@as(u32, 20), map.get(b).?.*);
    try std.testing.expectEqual(@as(u32, 30), map.get(c).?.*);
    map.verifyInvariants();

    // Remove last live? first remove c (last dense).
    try std.testing.expectEqual(@as(?u32, 30), map.remove(c));
    map.verifyInvariants();

    // Remove the sole remaining entity.
    try std.testing.expectEqual(@as(?u32, 20), map.remove(b));
    try std.testing.expect(map.isEmpty());
    map.verifyInvariants();

    // Reuse slot with bumped generation.
    const d = try map.insert(40);
    try std.testing.expect(map.get(b) == null);
    try std.testing.expectEqual(@as(u32, 40), map.get(d).?.*);
    try std.testing.expectEqual(d.slot, map.handleAtDense(0).slot);
    try std.testing.expectEqual(d.generation, map.handleAtDense(0).generation);
    map.verifyInvariants();

    map.clearRetainingCapacity();
    try std.testing.expect(map.isEmpty());
    try std.testing.expect(map.get(d) == null);
    map.verifyInvariants();
}

test "dense slot map retires slots at max generation" {
    var map = DenseSlotMap(u32).init(std.testing.allocator);
    defer map.deinit();

    const a = try map.insert(1);
    map.slots.items[a.slot].generation = std.math.maxInt(u32);
    const retired = @TypeOf(map).Handle{ .slot = a.slot, .generation = std.math.maxInt(u32) };
    try std.testing.expectEqual(@as(?u32, 1), map.remove(retired));

    map.clearRetainingCapacity();
    const b = try map.insert(2);
    try std.testing.expect(b.slot != a.slot);
    map.verifyInvariants();
}

test "secondary map tracks generational metadata" {
    const H = ids.Id(struct {});
    var side = SecondaryMap(H, []const u8).init(std.testing.allocator);
    defer side.deinit();

    const h1 = H.init(2, 1);
    const h2 = H.init(2, 2);
    try std.testing.expectEqual(@as(?[]const u8, null), try side.insert(h1, "first"));
    try std.testing.expectEqualStrings("first", side.get(h1).?.*);
    try std.testing.expect(side.get(h2) == null);
    // Overwriting with a newer generation replaces without treating old as match.
    try std.testing.expectEqual(@as(?[]const u8, null), try side.insert(h2, "second"));
    try std.testing.expect(side.get(h1) == null);
    try std.testing.expectEqualStrings("second", side.get(h2).?.*);
    try std.testing.expectEqualStrings("second", side.remove(h2).?);
    try std.testing.expectEqual(@as(usize, 0), side.count());
}
