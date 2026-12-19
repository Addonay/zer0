//! Typed action dispatch queue, generational destination validation, and
//! child-to-parent action mapping (`PickerAction -> ShellAction`) per
//! spec/39-authoring.md.
const std = @import("std");
const ids = @import("ids.zig");
const graph_mod = @import("graph.zig");

/// Generational destination token verifying that an action target is still live.
pub const Destination = struct {
    window: ids.Namespace = 0,
    node: ids.NodeId = ids.NodeId.invalid(),

    pub fn isValid(self: Destination) bool {
        return self.node.isValid();
    }

    pub fn eql(a: Destination, b: Destination) bool {
        return a.window == b.window and a.node.eql(b.node);
    }
};

/// Type-erased queued action delivered after the current effect/phase exits.
pub const ActionEnvelope = struct {
    destination: Destination,
    payload: *anyopaque,
    dispatch_fn: *const fn (*anyopaque, Destination) void,
    destroy_fn: *const fn (std.mem.Allocator, *anyopaque) void,
};

/// FIFO action queue that validates generational destinations before dispatch
/// and safely drops stale actions with counter accounting.
pub const ActionQueue = struct {
    allocator: std.mem.Allocator,
    items: std.ArrayList(ActionEnvelope) = .empty,
    capacity: usize,
    stale_dropped: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, capacity: usize) ActionQueue {
        return .{ .allocator = allocator, .capacity = capacity };
    }

    pub fn deinit(self: *ActionQueue) void {
        self.clear();
        self.items.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn clear(self: *ActionQueue) void {
        for (self.items.items) |env| {
            env.destroy_fn(self.allocator, env.payload);
        }
        self.items.clearRetainingCapacity();
    }

    pub fn len(self: *const ActionQueue) usize {
        return self.items.items.len;
    }

    pub fn enqueue(
        self: *ActionQueue,
        destination: Destination,
        payload: anytype,
        comptime dispatch_fn: fn (@TypeOf(payload), Destination) void,
    ) !void {
        if (self.items.items.len >= self.capacity) return error.QueueFull;
        const P = @TypeOf(payload);
        const boxed = try self.allocator.create(P);
        boxed.* = payload;
        errdefer self.allocator.destroy(boxed);

        try self.items.append(self.allocator, .{
            .destination = destination,
            .payload = boxed,
            .dispatch_fn = struct {
                fn call(raw: *anyopaque, dest: Destination) void {
                    const typed: *P = @ptrCast(@alignCast(raw));
                    dispatch_fn(typed.*, dest);
                }
            }.call,
            .destroy_fn = struct {
                fn destroy(alloc: std.mem.Allocator, raw: *anyopaque) void {
                    const typed: *P = @ptrCast(@alignCast(raw));
                    alloc.destroy(typed);
                }
            }.destroy,
        });
    }

    /// Drain all queued actions, checking destination liveness against `graph`.
    /// Stale destinations are destroyed and counted without invoking handlers.
    pub fn drain(self: *ActionQueue, graph: *graph_mod.Graph) usize {
        var dispatched: usize = 0;
        var batch: std.ArrayList(ActionEnvelope) = .empty;
        batch.appendSlice(self.allocator, self.items.items) catch {
            // Fall back to draining in-place if temporary slice fails.
            while (self.items.items.len > 0) {
                const env = self.items.orderedRemove(0);
                if (graph.isAlive(env.destination.node)) {
                    env.dispatch_fn(env.payload, env.destination);
                    dispatched += 1;
                } else {
                    self.stale_dropped += 1;
                    graph.stats.stale_actions += 1;
                    graph.trace.record(.{
                        .kind = .stale_drop,
                        .revision = graph.revision,
                        .node = env.destination.node,
                    });
                }
                env.destroy_fn(self.allocator, env.payload);
            }
            return dispatched;
        };
        defer batch.deinit(self.allocator);
        self.items.clearRetainingCapacity();

        for (batch.items) |env| {
            if (graph.isAlive(env.destination.node)) {
                env.dispatch_fn(env.payload, env.destination);
                dispatched += 1;
            } else {
                self.stale_dropped += 1;
                graph.stats.stale_actions += 1;
                graph.trace.record(.{
                    .kind = .stale_drop,
                    .revision = graph.revision,
                    .node = env.destination.node,
                });
            }
            env.destroy_fn(self.allocator, env.payload);
        }
        return dispatched;
    }
};

/// Typed child-to-parent action mapper (`ChildAction -> ParentAction`).
pub fn ActionMapper(comptime ChildAction: type, comptime ParentAction: type) type {
    return struct {
        destination: Destination,
        map_fn: *const fn (ChildAction) ParentAction,
        emit_fn: *const fn (*anyopaque, ParentAction, Destination) void,
        ctx: *anyopaque,

        const Self = @This();

        pub fn init(
            destination: Destination,
            ctx: anytype,
            comptime map_fn: fn (ChildAction) ParentAction,
            comptime emit_fn: fn (@TypeOf(ctx), ParentAction, Destination) void,
        ) Self {
            const Ctx = @TypeOf(ctx);
            comptime {
                if (@typeInfo(Ctx) != .pointer) @compileError("ActionMapper ctx must be a pointer");
            }
            return .{
                .destination = destination,
                .map_fn = map_fn,
                .ctx = @ptrCast(@constCast(ctx)),
                .emit_fn = struct {
                    fn emit(raw: *anyopaque, parent: ParentAction, dest: Destination) void {
                        const typed: Ctx = @ptrCast(@alignCast(raw));
                        emit_fn(typed, parent, dest);
                    }
                }.emit,
            };
        }

        pub fn send(self: Self, graph: *const graph_mod.Graph, child: ChildAction) bool {
            if (!graph.isAlive(self.destination.node)) return false;
            self.emit_fn(self.ctx, self.map_fn(child), self.destination);
            return true;
        }
    };
}

test "action mapper wraps child actions and queue drops stale targets" {
    const equality = @import("equality.zig");
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    const live_node = ids.toNodeId(try g.createCell(u32, 0, equality.defaultPolicy(u32)));
    const dead_node = ids.toNodeId(try g.createCell(u32, 0, equality.defaultPolicy(u32)));
    g.disposeNode(dead_node);

    const PickerAction = union(enum) { choose: u32, cancel };
    const ShellAction = union(enum) { project: PickerAction, save };

    const Sink = struct {
        last: ?ShellAction = null,
        fn onAction(self: *@This(), action: ShellAction, _: Destination) void {
            self.last = action;
        }
    };
    const wrap = struct {
        fn map(a: PickerAction) ShellAction {
            return .{ .project = a };
        }
    }.map;

    var sink = Sink{};
    const mapper = ActionMapper(PickerAction, ShellAction).init(
        .{ .window = 1, .node = live_node },
        &sink,
        wrap,
        Sink.onAction,
    );
    try std.testing.expect(mapper.send(&g, .{ .choose = 42 }));
    try std.testing.expectEqual(@as(u32, 42), sink.last.?.project.choose);

    const stale_mapper = ActionMapper(PickerAction, ShellAction).init(
        .{ .window = 1, .node = dead_node },
        &sink,
        wrap,
        Sink.onAction,
    );
    try std.testing.expect(!stale_mapper.send(&g, .cancel));

    var queue = ActionQueue.init(std.testing.allocator, 4);
    defer queue.deinit();
    var hits: usize = 0;
    const Payload = struct {
        count: *usize,
        fn run(self: @This(), _: Destination) void {
            self.count.* += 1;
        }
    };
    try queue.enqueue(.{ .window = 1, .node = live_node }, Payload{ .count = &hits }, Payload.run);
    try queue.enqueue(.{ .window = 1, .node = dead_node }, Payload{ .count = &hits }, Payload.run);
    try std.testing.expectEqual(@as(usize, 1), queue.drain(&g));
    try std.testing.expectEqual(@as(usize, 1), hits);
    try std.testing.expectEqual(@as(u64, 1), queue.stale_dropped);
    try std.testing.expectEqual(@as(u64, 1), g.stats.stale_actions);
}
