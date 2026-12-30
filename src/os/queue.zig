//! Single-threaded event queue with coalescing and a byte arena for event
//! payloads. Backends push while pumping, the application pops. Consecutive
//! pointer motion, resizes and relative motion for the same window collapse
//! into one event, so a busy frame never replays stale positions.
const std = @import("std");
const types = @import("types.zig");

const Event = types.Event;

pub const EventQueue = struct {
    allocator: std.mem.Allocator,
    events: std.ArrayList(Event) = .empty,
    head: usize = 0,
    /// Owns text, paths and clipboard bytes referenced by queued events.
    arena: std.heap.ArenaAllocator,
    /// Events dropped because memory ran out. Reported, never fatal.
    dropped: u64 = 0,
    coalesced: u64 = 0,

    pub fn init(allocator: std.mem.Allocator) EventQueue {
        return .{ .allocator = allocator, .arena = .init(allocator) };
    }

    pub fn deinit(self: *EventQueue) void {
        self.events.deinit(self.allocator);
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn len(self: *const EventQueue) usize {
        return self.events.items.len - self.head;
    }

    pub fn isEmpty(self: *const EventQueue) bool {
        return self.len() == 0;
    }

    /// Release payload memory once every queued event has been consumed.
    /// Called at the start of each pump.
    pub fn recycle(self: *EventQueue) void {
        if (self.head < self.events.items.len) return;
        self.events.clearRetainingCapacity();
        self.head = 0;
        _ = self.arena.reset(.retain_capacity);
    }

    pub fn push(self: *EventQueue, event: Event) void {
        if (self.tryCoalesce(event)) {
            self.coalesced += 1;
            return;
        }
        self.events.append(self.allocator, event) catch {
            self.dropped += 1;
        };
    }

    fn tryCoalesce(self: *EventQueue, event: Event) bool {
        if (self.len() == 0) return false;
        const last = &self.events.items[self.events.items.len - 1];
        if (last.window != event.window) return false;
        switch (event.data) {
            .pointer_motion => if (last.data == .pointer_motion) {
                last.* = event;
                return true;
            },
            .resized => if (last.data == .resized) {
                last.* = event;
                return true;
            },
            .relative_motion => |rm| if (last.data == .relative_motion) {
                const prev = last.data.relative_motion;
                last.data = .{ .relative_motion = .{
                    .dx = prev.dx + rm.dx,
                    .dy = prev.dy + rm.dy,
                    .dx_unaccel = prev.dx_unaccel + rm.dx_unaccel,
                    .dy_unaccel = prev.dy_unaccel + rm.dy_unaccel,
                } };
                last.time_ns = event.time_ns;
                return true;
            },
            .frame => if (last.data == .frame) return true,
            .modifiers => if (last.data == .modifiers) {
                last.* = event;
                return true;
            },
            else => {},
        }
        return false;
    }

    pub fn pop(self: *EventQueue) ?Event {
        if (self.head >= self.events.items.len) return null;
        const e = self.events.items[self.head];
        self.head += 1;
        return e;
    }

    pub fn peek(self: *const EventQueue) ?Event {
        if (self.head >= self.events.items.len) return null;
        return self.events.items[self.head];
    }

    /// Copy bytes into the payload arena. Returns null when memory runs out.
    pub fn dupe(self: *EventQueue, bytes: []const u8) ?[]const u8 {
        return self.arena.allocator().dupe(u8, bytes) catch null;
    }

    /// Copy a list of strings; short when memory runs out.
    pub fn dupeList(self: *EventQueue, list: []const []const u8) []const []const u8 {
        const out = self.arena.allocator().alloc([]const u8, list.len) catch return &.{};
        for (out, list, 0..) |*dst, s, i| dst.* = self.dupe(s) orelse return out[0..i];
        return out;
    }

    pub fn payloadAllocator(self: *EventQueue) std.mem.Allocator {
        return self.arena.allocator();
    }
};

test "motion and resize coalesce per window, other events do not" {
    var q: EventQueue = .init(std.testing.allocator);
    defer q.deinit();
    const w1: types.WindowId = @fromBackingInt(@intCast(1));
    const w2: types.WindowId = @fromBackingInt(@intCast(2));
    q.push(.{ .window = w1, .data = .{ .pointer_motion = .{ .x = 1, .y = 1 } } });
    q.push(.{ .window = w1, .data = .{ .pointer_motion = .{ .x = 2, .y = 2 } } });
    q.push(.{ .window = w2, .data = .{ .pointer_motion = .{ .x = 9, .y = 9 } } });
    q.push(.{ .window = w1, .data = .{ .key = .{ .key = .key_a, .physical = .key_a, .down = true } } });
    q.push(.{ .window = w1, .data = .{ .relative_motion = .{ .dx = 1, .dy = 2, .dx_unaccel = 1, .dy_unaccel = 2 } } });
    q.push(.{ .window = w1, .data = .{ .relative_motion = .{ .dx = 3, .dy = 4, .dx_unaccel = 3, .dy_unaccel = 4 } } });
    try std.testing.expectEqual(@as(usize, 4), q.len());
    try std.testing.expectEqual(@as(f32, 2), q.pop().?.data.pointer_motion.x);
    try std.testing.expectEqual(@as(f32, 9), q.pop().?.data.pointer_motion.x);
    try std.testing.expect(q.pop().?.data == .key);
    const rm = q.pop().?.data.relative_motion;
    try std.testing.expectEqual(@as(f32, 4), rm.dx);
    try std.testing.expectEqual(@as(f32, 6), rm.dy);
    try std.testing.expect(q.pop() == null);
    q.recycle();
    try std.testing.expectEqual(@as(usize, 0), q.events.items.len);
}

test "payload bytes survive until recycle" {
    var q: EventQueue = .init(std.testing.allocator);
    defer q.deinit();
    const s = q.dupe("héllo").?;
    q.push(.{ .data = .{ .text = s } });
    q.recycle(); // not drained: keeps payload
    try std.testing.expectEqualStrings("héllo", q.pop().?.data.text);
    q.recycle();
    try std.testing.expect(q.isEmpty());
}
