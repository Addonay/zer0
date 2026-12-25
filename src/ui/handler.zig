//! Generational action handlers, typed `Sink(Action)` capabilities, and safe
//! value-captured action dispatch (never retaining pointers to loop variables)
//! per spec/39-authoring.md and spec/51-composition.md.
const std = @import("std");
const ids = @import("ids.zig");
const descriptor = @import("descriptor.zig");

pub const DispatchStatus = enum(u8) {
    dispatched,
    stale_destination,
    wrong_event,
    disabled,
    busy,
};

pub const HandlerEntry = struct {
    generation: u32 = 1,
    alive: bool = false,
    mount: ids.MountId = ids.MountId.invalid(),
    event: descriptor.HandlerEvent = .activate,
    /// Action payload copied by value (no dangling pointers to stack loops!).
    payload: [max_payload]u8 = @splat(0),
    payload_len: u16 = 0,
    sink_ctx: *anyopaque = undefined,
    sink_dest: ids.RoutedMount = .{},
    destroy_sink_fn: ?*const fn (std.mem.Allocator, *anyopaque) void = null,
    dispatch_fn: *const fn (*anyopaque, ids.RoutedMount, []const u8) void = undefined,
    next_free: u32 = invalid_slot,

    pub const max_payload: usize = 64;
    const invalid_slot: u32 = std.math.maxInt(u32);
};

/// Typed generational action sink passed into reusable components
/// (spec/51-composition.md). Stores a destination generation and an erased
/// receiver pointer so actions can never fire on a replaced mount.
pub fn Sink(comptime Action: type) type {
    return struct {
        destination: ids.RoutedMount,
        ctx: *anyopaque,
        emit_fn: *const fn (*anyopaque, Action, ids.RoutedMount) void,

        const Self = @This();

        pub fn init(
            destination: ids.RoutedMount,
            ctx: anytype,
            comptime emit_fn: fn (@TypeOf(ctx), Action, ids.RoutedMount) void,
        ) Self {
            const Ctx = @TypeOf(ctx);
            comptime {
                if (@typeInfo(Ctx) != .pointer) @compileError("Sink ctx must be a pointer");
            }
            return .{
                .destination = destination,
                .ctx = @ptrCast(@constCast(ctx)),
                .emit_fn = struct {
                    fn call(raw: *anyopaque, action: Action, dest: ids.RoutedMount) void {
                        const typed: Ctx = @ptrCast(@alignCast(raw));
                        emit_fn(typed, action, dest);
                    }
                }.call,
            };
        }

        pub fn send(self: Self, action: Action) void {
            self.emit_fn(self.ctx, action, self.destination);
        }

        /// Wrap this `Sink(ParentAction)` into a `Sink(ChildAction)` via `map_fn`.
        pub fn map(
            self: Self,
            comptime ChildAction: type,
            comptime map_fn: fn (ChildAction) Action,
            child_destination: ids.RoutedMount,
            storage: *MappedSinkCtx(ChildAction, Action),
        ) Sink(ChildAction) {
            storage.* = .{ .parent = self, .map_fn = map_fn };
            return Sink(ChildAction).init(child_destination, storage, MappedSinkCtx(ChildAction, Action).emit);
        }
    };
}

pub fn MappedSinkCtx(comptime ChildAction: type, comptime ParentAction: type) type {
    return struct {
        parent: Sink(ParentAction),
        map_fn: *const fn (ChildAction) ParentAction,

        fn emit(self: *@This(), child: ChildAction, _: ids.RoutedMount) void {
            self.parent.send(self.map_fn(child));
        }
    };
}

/// Recording sink helper for unit tests and headless feature verification.
pub fn RecordingSink(comptime Action: type) type {
    return struct {
        allocator: std.mem.Allocator,
        events: std.ArrayList(Action) = .empty,

        const Self = @This();

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        pub fn deinit(self: *Self) void {
            self.events.deinit(self.allocator);
            self.* = undefined;
        }

        pub fn sink(self: *Self, destination: ids.RoutedMount) Sink(Action) {
            return Sink(Action).init(destination, self, record);
        }

        fn record(self: *Self, action: Action, _: ids.RoutedMount) void {
            self.events.append(self.allocator, action) catch {};
        }
    };
}

/// Generational pool of retained event handlers attached to mounts.
pub const HandlerTable = struct {
    allocator: std.mem.Allocator,
    entries: std.ArrayList(HandlerEntry) = .empty,
    free_head: u32 = HandlerEntry.invalid_slot,
    live_count: usize = 0,
    stale_dispatches: u64 = 0,

    pub fn init(allocator: std.mem.Allocator) HandlerTable {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *HandlerTable) void {
        self.clearAll();
        self.entries.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn clearAll(self: *HandlerTable) void {
        for (self.entries.items) |*rec| {
            if (rec.alive) {
                if (rec.destroy_sink_fn) |destroy| destroy(self.allocator, rec.sink_ctx);
                rec.alive = false;
                rec.generation +%= 1;
                if (rec.generation == 0) rec.generation = 1;
            }
        }
        self.entries.clearRetainingCapacity();
        self.free_head = HandlerEntry.invalid_slot;
        self.live_count = 0;
    }

    /// Bind a typed value payload by copy (rejecting raw pointers automatically
    /// at comptime unless caller uses an explicit adapter).
    pub fn register(
        self: *HandlerTable,
        mount: ids.MountId,
        event: descriptor.HandlerEvent,
        comptime Action: type,
        value: Action,
        sink: Sink(Action),
    ) !ids.HandlerId {
        comptime {
            if (@sizeOf(Action) > HandlerEntry.max_payload) {
                @compileError("action payload exceeds inline HandlerEntry size; pass an owned resource ID instead");
            }
            if (@typeInfo(Action) == .pointer) {
                @compileError("raw pointers cannot be stored inside UI action bindings");
            }
        }
        var payload_buf: [HandlerEntry.max_payload]u8 = @splat(0);
        if (@sizeOf(Action) > 0) {
            @memcpy(payload_buf[0..@sizeOf(Action)], std.mem.asBytes(&value));
        }
        const erased_dispatch = struct {
            fn call(raw_ctx: *anyopaque, dest: ids.RoutedMount, bytes: []const u8) void {
                const S = struct {
                    ctx: *anyopaque,
                    emit: *const fn (*anyopaque, Action, ids.RoutedMount) void,
                };
                const saved: *const S = @ptrCast(@alignCast(raw_ctx));
                var action: Action = undefined;
                if (@sizeOf(Action) > 0) {
                    @memcpy(std.mem.asBytes(&action), bytes[0..@sizeOf(Action)]);
                }
                saved.emit(saved.ctx, action, dest);
            }
        }.call;

        const SavedSink = struct {
            ctx: *anyopaque,
            emit: *const fn (*anyopaque, Action, ids.RoutedMount) void,
        };
        const saved_sink = try self.allocator.create(SavedSink);
        saved_sink.* = .{ .ctx = sink.ctx, .emit = sink.emit_fn };
        errdefer self.allocator.destroy(saved_sink);

        const destroy_sink = struct {
            fn free(alloc: std.mem.Allocator, raw: *anyopaque) void {
                alloc.destroy(@as(*SavedSink, @ptrCast(@alignCast(raw))));
            }
        }.free;

        // Store the owned thunk pointer right inside `sink_ctx` and free on removal.
        var slot: u32 = undefined;
        var generation: u32 = 1;
        if (self.free_head != HandlerEntry.invalid_slot) {
            slot = self.free_head;
            const rec = &self.entries.items[slot];
            self.free_head = rec.next_free;
            generation = rec.generation;
            rec.* = .{
                .generation = generation,
                .alive = true,
                .mount = mount,
                .event = event,
                .payload = payload_buf,
                .payload_len = @sizeOf(Action),
                .sink_ctx = saved_sink,
                .sink_dest = sink.destination,
                .destroy_sink_fn = destroy_sink,
                .dispatch_fn = erased_dispatch,
            };
        } else {
            slot = @intCast(self.entries.items.len);
            try self.entries.append(self.allocator, .{
                .generation = 1,
                .alive = true,
                .mount = mount,
                .event = event,
                .payload = payload_buf,
                .payload_len = @sizeOf(Action),
                .sink_ctx = saved_sink,
                .sink_dest = sink.destination,
                .destroy_sink_fn = destroy_sink,
                .dispatch_fn = erased_dispatch,
            });
        }
        self.live_count += 1;
        return ids.HandlerId.init(slot, generation);
    }

    pub fn deinitAll(self: *HandlerTable) void {
        self.entries.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn registerRaw(
        self: *HandlerTable,
        mount: ids.MountId,
        event: descriptor.HandlerEvent,
        sink_ctx: *anyopaque,
        payload_bytes: []const u8,
        dispatch_fn: *const fn (*anyopaque, ids.RoutedMount, []const u8) void,
    ) !ids.HandlerId {
        std.debug.assert(payload_bytes.len <= HandlerEntry.max_payload);
        var buf: [HandlerEntry.max_payload]u8 = @splat(0);
        if (payload_bytes.len > 0) @memcpy(buf[0..payload_bytes.len], payload_bytes);

        var slot: u32 = undefined;
        var generation: u32 = 1;
        if (self.free_head != HandlerEntry.invalid_slot) {
            slot = self.free_head;
            const rec = &self.entries.items[slot];
            self.free_head = rec.next_free;
            generation = rec.generation;
            rec.* = .{
                .generation = generation,
                .alive = true,
                .mount = mount,
                .event = event,
                .payload = buf,
                .payload_len = @intCast(payload_bytes.len),
                .sink_ctx = sink_ctx,
                .dispatch_fn = dispatch_fn,
            };
        } else {
            slot = @intCast(self.entries.items.len);
            try self.entries.append(self.allocator, .{
                .generation = 1,
                .alive = true,
                .mount = mount,
                .event = event,
                .payload = buf,
                .payload_len = @intCast(payload_bytes.len),
                .sink_ctx = sink_ctx,
                .dispatch_fn = dispatch_fn,
            });
        }
        self.live_count += 1;
        return ids.HandlerId.init(slot, generation);
    }

    pub fn remove(self: *HandlerTable, id: ids.HandlerId) void {
        if (!id.isValid() or id.slot >= self.entries.items.len) return;
        const rec = &self.entries.items[id.slot];
        if (!rec.alive or rec.generation != id.generation) return;
        if (rec.destroy_sink_fn) |destroy| destroy(self.allocator, rec.sink_ctx);
        rec.destroy_sink_fn = null;
        rec.alive = false;
        if (rec.generation == std.math.maxInt(u32)) {
            rec.next_free = HandlerEntry.invalid_slot;
        } else {
            rec.generation += 1;
            rec.next_free = self.free_head;
            self.free_head = id.slot;
        }
        self.live_count -= 1;
    }

    /// Dispatch verifying handle generation, mount generation, event, and flags.
    pub fn dispatch(
        self: *HandlerTable,
        id: ids.HandlerId,
        expected_mount: ids.MountId,
        event: descriptor.HandlerEvent,
        enabled: bool,
        busy: bool,
    ) DispatchStatus {
        if (!id.isValid() or id.slot >= self.entries.items.len) {
            self.stale_dispatches += 1;
            return .stale_destination;
        }
        const rec = &self.entries.items[id.slot];
        if (!rec.alive or rec.generation != id.generation or !rec.mount.eql(expected_mount)) {
            self.stale_dispatches += 1;
            return .stale_destination;
        }
        if (rec.event != event) return .wrong_event;
        if (!enabled) return .disabled;
        if (busy) return .busy;
        rec.dispatch_fn(rec.sink_ctx, rec.sink_dest, rec.payload[0..rec.payload_len]);
        return .dispatched;
    }

    /// Remove every handler registered for `mount`.
    pub fn removeForMount(self: *HandlerTable, mount: ids.MountId) usize {
        var removed: usize = 0;
        for (self.entries.items, 0..) |rec, i| {
            if (rec.alive and rec.mount.eql(mount)) {
                self.remove(ids.HandlerId.init(@intCast(i), rec.generation));
                removed += 1;
            }
        }
        return removed;
    }
};

test "recording sink, mapped sink, and handler table enforce generations and flags" {
    const PickerAction = union(enum) { choose: u32, cancel };
    const ShellAction = union(enum) { project: PickerAction, save };

    var rec = RecordingSink(ShellAction).init(std.testing.allocator);
    defer rec.deinit();

    const dest = ids.RoutedMount.init(1, ids.MountId.init(4, 2));
    const shell_sink = rec.sink(dest);
    var mapped_ctx: MappedSinkCtx(PickerAction, ShellAction) = undefined;
    const picker_sink = shell_sink.map(PickerAction, struct {
        fn wrap(a: PickerAction) ShellAction {
            return .{ .project = a };
        }
    }.wrap, dest, &mapped_ctx);

    picker_sink.send(.{ .choose = 7 });
    try std.testing.expectEqual(@as(usize, 1), rec.events.items.len);
    try std.testing.expectEqual(@as(u32, 7), rec.events.items[0].project.choose);

    var table = HandlerTable.init(std.testing.allocator);
    defer table.deinit();
    const h = try table.register(dest.id, .activate, ShellAction, .save, shell_sink);

    try std.testing.expectEqual(DispatchStatus.disabled, table.dispatch(h, dest.id, .activate, false, false));
    try std.testing.expectEqual(DispatchStatus.busy, table.dispatch(h, dest.id, .activate, true, true));
    try std.testing.expectEqual(DispatchStatus.dispatched, table.dispatch(h, dest.id, .activate, true, false));
    try std.testing.expectEqual(@as(usize, 2), rec.events.items.len);

    // Wrong mount generation returns stale_destination.
    const stale_mount = ids.MountId.init(4, 3);
    try std.testing.expectEqual(DispatchStatus.stale_destination, table.dispatch(h, stale_mount, .activate, true, false));
    try std.testing.expectEqual(@as(usize, 1), table.removeForMount(dest.id));
    try std.testing.expectEqual(@as(usize, 0), table.live_count);
}
