//! Generational slot storage with stable typed handles.
const std = @import("std");
const ids = @import("../core/ids.zig");

pub fn SlotMap(comptime T: type) type {
    return struct {
        allocator: std.mem.Allocator,
        entries: []Entry = &.{},
        free_head: u32 = none,
        len: usize = 0,

        const Self = @This();
        pub const Handle = ids.Id(Self);
        pub const none = std.math.maxInt(u32);

        const Entry = struct {
            generation: u32 = 1,
            payload: union(enum) {
                value: T,
                next_free: u32,
            },
        };

        pub const Item = struct { handle: Handle, value: *T };

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        pub fn deinit(self: *Self) void {
            self.allocator.free(self.entries);
            self.* = undefined;
        }

        pub fn count(self: *const Self) usize {
            return self.len;
        }

        pub fn isEmpty(self: *const Self) bool {
            return self.len == 0;
        }

        fn grow(self: *Self) !void {
            const old_len = self.entries.len;
            const new_len = if (old_len == 0) 8 else old_len * 2;
            self.entries = try self.allocator.realloc(self.entries, new_len);
            var i = new_len;
            while (i > old_len) {
                i -= 1;
                self.entries[i] = .{ .generation = 1, .payload = .{ .next_free = self.free_head } };
                self.free_head = @intCast(i);
            }
        }

        fn resolve(self: *const Self, handle: Handle) ?*Entry {
            if (!handle.isValid() or handle.slot >= self.entries.len) return null;
            const entry = &self.entries[handle.slot];
            if (entry.generation != handle.generation) return null;
            return entry;
        }

        pub fn insert(self: *Self, value: T) !Handle {
            if (self.free_head == none) try self.grow();
            const index = self.free_head;
            const entry = &self.entries[index];
            self.free_head = entry.payload.next_free;
            entry.payload = .{ .value = value };
            self.len += 1;
            return .{ .slot = index, .generation = entry.generation };
        }

        pub fn get(self: *Self, handle: Handle) ?*T {
            const entry = self.resolve(handle) orelse return null;
            return switch (entry.payload) {
                .value => |*value| value,
                .next_free => null,
            };
        }

        pub fn getConst(self: *const Self, handle: Handle) ?*const T {
            if (!handle.isValid() or handle.slot >= self.entries.len) return null;
            const entry = &self.entries[handle.slot];
            if (entry.generation != handle.generation) return null;
            return switch (entry.payload) {
                .value => |*value| value,
                .next_free => null,
            };
        }

        pub fn contains(self: *Self, handle: Handle) bool {
            return self.get(handle) != null;
        }

        pub fn remove(self: *Self, handle: Handle) ?T {
            const entry = self.resolve(handle) orelse return null;
            const value = switch (entry.payload) {
                .value => |v| v,
                .next_free => return null,
            };
            if (entry.generation == std.math.maxInt(u32)) {
                // Retire instead of wrapping into an aliasing generation.
                entry.payload = .{ .next_free = none };
            } else {
                entry.generation += 1;
                entry.payload = .{ .next_free = self.free_head };
                self.free_head = handle.slot;
            }
            self.len -= 1;
            return value;
        }

        /// Invalidate every handle but keep storage for reuse.
        pub fn clearRetainingCapacity(self: *Self) void {
            self.free_head = none;
            var i = self.entries.len;
            while (i > 0) {
                i -= 1;
                const entry = &self.entries[i];
                switch (entry.payload) {
                    .value => {
                        if (entry.generation == std.math.maxInt(u32)) {
                            entry.payload = .{ .next_free = none };
                            continue;
                        }
                        entry.generation += 1;
                    },
                    .next_free => {
                        if (entry.generation == std.math.maxInt(u32)) continue;
                    },
                }
                entry.payload = .{ .next_free = self.free_head };
                self.free_head = @intCast(i);
            }
            self.len = 0;
        }

        pub const Iterator = struct {
            map: *Self,
            index: u32 = 0,

            pub fn next(it: *Iterator) ?Item {
                while (it.index < it.map.entries.len) {
                    const index = it.index;
                    it.index += 1;
                    const entry = &it.map.entries[index];
                    switch (entry.payload) {
                        .value => |*value| return .{
                            .handle = .{ .slot = index, .generation = entry.generation },
                            .value = value,
                        },
                        .next_free => {},
                    }
                }
                return null;
            }
        };

        pub fn iterator(self: *Self) Iterator {
            return .{ .map = self };
        }
    };
}

test "slot map handles survive growth and detect staleness" {
    var map = SlotMap(u32).init(std.testing.allocator);
    defer map.deinit();

    var handles: [20]@TypeOf(map).Handle = undefined;
    for (&handles, 0..) |*handle, i| {
        handle.* = try map.insert(@intCast(i));
    }
    for (handles, 0..) |handle, i| {
        try std.testing.expectEqual(@as(u32, @intCast(i)), map.get(handle).?.*);
    }

    const removed = map.remove(handles[7]).?;
    try std.testing.expectEqual(@as(u32, 7), removed);
    try std.testing.expect(map.get(handles[7]) == null);
    try std.testing.expectEqual(@as(usize, 19), map.count());

    const replacement = try map.insert(99);
    try std.testing.expectEqual(handles[7].slot, replacement.slot);
    try std.testing.expect(handles[7].generation != replacement.generation);
    try std.testing.expectEqual(@as(u32, 99), map.get(replacement).?.*);
}

test "slot map iteration and clearing" {
    var map = SlotMap([]const u8).init(std.testing.allocator);
    defer map.deinit();
    _ = try map.insert("a");
    const b = try map.insert("b");
    _ = try map.insert("c");
    _ = map.remove(b);

    var sum: usize = 0;
    var it = map.iterator();
    while (it.next()) |item| sum += item.value.len;
    try std.testing.expectEqual(@as(usize, 2), sum);

    map.clearRetainingCapacity();
    try std.testing.expectEqual(@as(usize, 0), map.count());
    try std.testing.expect(map.get(b) == null);
    const fresh = try map.insert("d");
    try std.testing.expect(map.get(fresh) != null);
}

test "slot map keeps retired slots out of the free list after clear" {
    var map = SlotMap(u32).init(std.testing.allocator);
    defer map.deinit();

    const h = try map.insert(42);
    // Force generation to maxInt so removal retires the slot.
    map.entries[h.slot].generation = std.math.maxInt(u32);
    const retired = @TypeOf(map).Handle{ .slot = h.slot, .generation = std.math.maxInt(u32) };
    try std.testing.expectEqual(@as(?u32, 42), map.remove(retired));

    map.clearRetainingCapacity();
    // Re-inserting must not reuse the retired slot.
    var saw_retired_slot = false;
    for (0..16) |i| {
        const next = try map.insert(@intCast(i));
        if (next.slot == h.slot) saw_retired_slot = true;
    }
    try std.testing.expect(!saw_retired_slot);
}
