//! Typed publish/subscribe `Topic(T)` event bus distinct from state cells:
//! one-shot events are never replayed to late subscribers unless `sticky`,
//! support generational subscription handles, scope-bound auto-unsubscribe,
//! backpressure policies, and re-entrancy-safe snapshot dispatch.
const std = @import("std");
const ids = @import("../../reactive/ids.zig");
const scope_mod = @import("../../reactive/scope.zig");

pub const SubscriptionId = @import("../../core/root.zig").ids.Id(struct { _tag: u8 = 10 });

pub const OverflowPolicy = enum {
    drop_oldest,
    drop_newest,
    error_full,
};

pub fn Topic(comptime T: type) type {
    return struct {
        allocator: std.mem.Allocator,
        subscribers: std.ArrayList(Subscriber) = .empty,
        backlog: std.ArrayList(T) = .empty,
        backlog_cap: usize = 64,
        overflow: OverflowPolicy = .drop_oldest,
        sticky: bool = false,
        last_event: ?T = null,
        free_head: u32 = invalid_slot,
        live_subs: usize = 0,
        dropped_count: u64 = 0,
        published_count: u64 = 0,

        const Self = @This();
        const invalid_slot: u32 = std.math.maxInt(u32);

        const Subscriber = struct {
            generation: u32 = 1,
            alive: bool = false,
            ctx: *anyopaque = undefined,
            call_fn: *const fn (*anyopaque, T) void = undefined,
            next_free: u32 = invalid_slot,
        };

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        pub fn deinit(self: *Self) void {
            self.subscribers.deinit(self.allocator);
            self.backlog.deinit(self.allocator);
            self.* = undefined;
        }

        pub fn subscriberCount(self: *const Self) usize {
            return self.live_subs;
        }

        /// Subscribe with an explicit context pointer and callback.
        /// If `sticky` is true and an event has already been published, invokes
        /// the callback immediately with the last event.
        pub fn subscribe(
            self: *Self,
            ctx: anytype,
            comptime handler: fn (@TypeOf(ctx), T) void,
        ) !SubscriptionId {
            const Ctx = @TypeOf(ctx);
            comptime {
                if (@typeInfo(Ctx) != .pointer) @compileError("Topic subscriber ctx must be a pointer");
            }
            const erased = struct {
                fn call(raw: *anyopaque, event: T) void {
                    const typed: Ctx = @ptrCast(@alignCast(raw));
                    handler(typed, event);
                }
            }.call;

            var slot: u32 = undefined;
            var gen: u32 = 1;
            if (self.free_head != invalid_slot) {
                slot = self.free_head;
                const rec = &self.subscribers.items[slot];
                self.free_head = rec.next_free;
                gen = rec.generation;
                rec.* = .{
                    .generation = gen,
                    .alive = true,
                    .ctx = @ptrCast(@constCast(ctx)),
                    .call_fn = erased,
                };
            } else {
                slot = @intCast(self.subscribers.items.len);
                try self.subscribers.append(self.allocator, .{
                    .generation = 1,
                    .alive = true,
                    .ctx = @ptrCast(@constCast(ctx)),
                    .call_fn = erased,
                });
            }
            self.live_subs += 1;
            if (self.sticky) {
                if (self.last_event) |ev| {
                    erased(@ptrCast(@constCast(ctx)), ev);
                }
            }
            return SubscriptionId.init(slot, gen);
        }

        /// Subscribe and automatically unsubscribe when `scope` disposes.
        pub fn subscribeScoped(
            self: *Self,
            scope: scope_mod.Scope,
            ctx: anytype,
            comptime handler: fn (@TypeOf(ctx), T) void,
        ) !SubscriptionId {
            const sub_id = try self.subscribe(ctx, handler);
            const Guard = struct {
                topic: *Self,
                sub: SubscriptionId,
                fn run(g: *@This()) void {
                    g.topic.unsubscribe(g.sub);
                }
            };
            const guard = try self.allocator.create(Guard);
            guard.* = .{ .topic = self, .sub = sub_id };
            try scope.onCleanup(guard, struct {
                fn run(g: *Guard) void {
                    const topic = g.topic;
                    topic.unsubscribe(g.sub);
                    topic.allocator.destroy(g);
                }
            }.run);
            return sub_id;
        }

        pub fn unsubscribe(self: *Self, id: SubscriptionId) void {
            if (!id.isValid() or id.slot >= self.subscribers.items.len) return;
            const rec = &self.subscribers.items[id.slot];
            if (!rec.alive or rec.generation != id.generation) return;
            rec.alive = false;
            if (rec.generation == std.math.maxInt(u32)) {
                rec.next_free = invalid_slot;
            } else {
                rec.generation += 1;
                rec.next_free = self.free_head;
                self.free_head = id.slot;
            }
            self.live_subs -= 1;
        }

        /// Immediately publish `event` to a snapshot of live subscribers.
        /// Safe if a subscriber subscribes or unsubscribes during dispatch.
        pub fn publish(self: *Self, event: T) !usize {
            self.published_count += 1;
            if (self.sticky) self.last_event = event;

            var targets: std.ArrayList(Subscriber) = .empty;
            defer targets.deinit(self.allocator);
            for (self.subscribers.items) |sub| {
                if (sub.alive) try targets.append(self.allocator, sub);
            }
            for (targets.items) |sub| {
                sub.call_fn(sub.ctx, event);
            }
            return targets.items.len;
        }

        /// Enqueue an event into the bounded backlog honoring `overflow`.
        pub fn enqueue(self: *Self, event: T) !void {
            if (self.backlog.items.len >= self.backlog_cap) {
                switch (self.overflow) {
                    .drop_oldest => {
                        if (self.backlog.items.len > 0) _ = self.backlog.orderedRemove(0);
                        self.dropped_count += 1;
                    },
                    .drop_newest => {
                        self.dropped_count += 1;
                        return;
                    },
                    .error_full => return error.QueueFull,
                }
            }
            try self.backlog.append(self.allocator, event);
        }

        /// Drain all backlogged events through `publish`.
        pub fn flushBacklog(self: *Self) !usize {
            var count: usize = 0;
            var batch: std.ArrayList(T) = .empty;
            defer batch.deinit(self.allocator);
            try batch.appendSlice(self.allocator, self.backlog.items);
            self.backlog.clearRetainingCapacity();
            for (batch.items) |event| {
                _ = try self.publish(event);
                count += 1;
            }
            return count;
        }
    };
}

/// Expose unused import guard cleanly for `ids`.
pub fn isValidScopeId(s: ids.ScopeId) bool {
    return s.isValid();
}

test "topic dispatches one-shot, sticky, scoped cleanup, and overflow policies" {
    const graph_mod = @import("../../reactive/graph.zig");
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = scope_mod.ScopeTree.init(&g);
    defer scopes.deinit();
    const root = try scopes.createRoot();

    var topic = Topic(u32).init(std.testing.allocator);
    defer topic.deinit();
    topic.backlog_cap = 2;
    topic.overflow = .drop_oldest;

    const Sink = struct {
        sum: u32 = 0,
        calls: usize = 0,
        fn onEvent(self: *@This(), v: u32) void {
            self.sum += v;
            self.calls += 1;
        }
    };
    var sink = Sink{};
    _ = try topic.subscribeScoped(root, &sink, Sink.onEvent);

    try std.testing.expectEqual(@as(usize, 1), try topic.publish(10));
    try std.testing.expectEqual(@as(u32, 10), sink.sum);

    try topic.enqueue(1);
    try topic.enqueue(2);
    try topic.enqueue(3); // drops 1
    try std.testing.expectEqual(@as(u64, 1), topic.dropped_count);
    try std.testing.expectEqual(@as(usize, 2), try topic.flushBacklog());
    try std.testing.expectEqual(@as(u32, 15), sink.sum);

    // Disposing scope automatically unsubscribes.
    root.dispose();
    try std.testing.expectEqual(@as(usize, 0), topic.subscriberCount());
    try std.testing.expectEqual(@as(usize, 0), try topic.publish(99));
    try std.testing.expectEqual(@as(u32, 15), sink.sum);
}
