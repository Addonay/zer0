//! An app as a library that `hmr/host.zig` loads again whenever its source
//! changed. The app's own `main` runs as always, on a thread of its own, up to
//! `app.run()`. There it waits while the host works with its first window, and
//! returns from `run` when the next library is there.
const std = @import("std");
const abi = @import("abi.zig");
const application = @import("../design/application.zig");
const event_mod = @import("../design/event.zig");
const reactive = @import("../reactive/root.zig");
const screen = @import("../design/screen.zig");
const state = @import("state.zig");
const types = @import("../app/types.zig");
const ui = @import("../ui/root.zig");
const ui_handle = @import("../app/ui_handle.zig");
const os = @import("../os/types.zig");

const Application = application.Application;
const Event = event_mod.Event;
const Host = application.Host;
const Window = application.Window;

const log = std.log.scoped(.zer0);

comptime {
    if (@sizeOf(Event) > abi.OpaqueAction.max_bytes) {
        @compileError("OpaqueAction.max_bytes must hold an Event");
    }
}

/// Export `main` of an app as the library's entry. `addHotReload` in zer0's
/// `build.zig` writes the file that calls this.
pub fn exportMain(comptime main: anytype) void {
    @export(&Guest(main).entry, .{ .name = abi.ENTRY_SYMBOL });
}

/// The one app in this library.
const Running = struct {
    gpa: std.mem.Allocator,
    /// Errors of the host's would have other numbers, so the library has an
    /// `Io` of its own.
    threaded: std.Io.Threaded,
    arena: std.heap.ArenaAllocator,
    init: std.process.Init,
    thread: std.Thread,
    /// `main` has come to `run`, or ended before.
    ready: std.Io.Event = .unset,
    stop: std.Io.Event = .unset,
    host: ?Host = null,
    runs: bool = false,
    failed: ?anyerror = null,
};

var running: ?*Running = null;

const stage: Application.Stage = .{ .open = open, .run = run };

fn open(window: *Window) anyerror!void {
    const self = running.?;
    if (self.host == null) {
        self.host = .{ .window = window };
        return;
    }
    log.warn("hot reload shows the first window only", .{});
    window.closed = true;
}

fn run(_: *Application) anyerror!void {
    const self = running.?;
    if (self.host == null) return;
    const io = self.threaded.io();
    self.runs = true;
    self.ready.set(io);
    self.stop.waitUncancelable(io);
}

fn Guest(comptime main: anytype) type {
    return struct {
        fn entry() callconv(.c) *const abi.GuestVTable {
            return &vtable;
        }

        const vtable: abi.GuestVTable = .{
            .abi_version = abi.ABI_VERSION,
            .abi_hash = abi.abi_hash,
            .create = create,
            .destroy = destroy,
            .window_hints = windowHints,
            .schema = schema,
            .capture_state = captureState,
            .restore_state = restoreState,
            .start = start,
            .set_frame = setFrame,
            .prepare = prepare,
            .frame_hook_due = frameHookDue,
            .on_frame = onFrame,
            .view = view,
            .needs_rebuild = needsRebuild,
            .on_action = onAction,
            .on_payload = onPayload,
            .on_key = onKey,
            .on_drop = onDrop,
            .on_appearance = onAppearance,
            .on_os_event = onOsEvent,
            .may_close = mayClose,
        };

        fn create(init: *const std.process.Init, why: *abi.Failure) callconv(.c) ?*anyopaque {
            const self = init.gpa.create(Running) catch {
                why.say("no memory");
                return null;
            };
            begin(self, init.*) catch |err| {
                why.say(switch (err) {
                    error.NoWindow => "main has to open a window and call run",
                    else => @errorName(err),
                });
                end(self);
                return null;
            };
            return self;
        }

        fn begin(self: *Running, init: std.process.Init) !void {
            self.* = .{
                .gpa = init.gpa,
                .threaded = .init(init.gpa, .{}),
                .arena = .init(init.gpa),
                .init = init,
                .thread = undefined,
            };
            self.init.io = self.threaded.io();
            self.init.arena = &self.arena;
            application.host_stage = &stage;
            running = self;
            self.thread = try std.Thread.spawn(.{}, callMain, .{self});
            self.ready.waitUncancelable(self.threaded.io());
            if (self.runs) return;
            self.thread.join();
            return self.failed orelse error.NoWindow;
        }

        fn callMain(self: *Running) void {
            defer if (!self.runs) self.ready.set(self.threaded.io());
            const Result = @typeInfo(@TypeOf(main)).@"fn".return_type.?;
            const result = switch (@typeInfo(@TypeOf(main)).@"fn".param_types.len) {
                0 => main(),
                else => main(argument(self)),
            };
            if (@typeInfo(Result) == .error_union) _ = result catch |err| {
                self.failed = err;
                if (self.runs) log.err("main: {s}", .{@errorName(err)});
            };
        }

        fn argument(self: *Running) @typeInfo(@TypeOf(main)).@"fn".param_types[0].? {
            const Wanted = @typeInfo(@TypeOf(main)).@"fn".param_types[0].?;
            return if (Wanted == std.process.Init) self.init else self.init.minimal;
        }
    };
}

fn end(self: *Running) void {
    self.arena.deinit();
    self.threaded.deinit();
    running = null;
    self.gpa.destroy(self);
}

fn destroy(raw: *anyopaque) callconv(.c) void {
    const self: *Running = @ptrCast(@alignCast(raw));
    self.host.?.gone();
    self.stop.set(self.threaded.io());
    self.thread.join();
    end(self);
}

fn hostOf(raw: *anyopaque) *Host {
    const self: *Running = @ptrCast(@alignCast(raw));
    return &self.host.?;
}

fn windowHints(raw: *anyopaque, out: *abi.WindowHints) callconv(.c) void {
    const options = hostOf(raw).window.engineOptions();
    out.* = .{
        .title = options.title,
        .width = options.width,
        .height = options.height,
        .custom_chrome = options.custom_chrome,
        .escape_quits = options.escape_quits,
        .transparent = options.transparent,
        .blur_behind = options.blur_behind,
        .corner_radius = options.corner_radius,
        .linear_blending = options.linear_blending,
        .inspector = options.inspector,
        .clear_color = options.clear_color,
    };
}

fn schema(raw: *anyopaque) callconv(.c) u64 {
    return hostOf(raw).window.root.reload.schema;
}

fn captureState(raw: *anyopaque, bag: *state.StateBag) callconv(.c) bool {
    const root = hostOf(raw).window.root;
    bag.clear();
    root.reload.capture(root.pointer, bag) catch return false;
    return true;
}

fn restoreState(raw: *anyopaque, bag: *const state.StateBag) callconv(.c) usize {
    const root = hostOf(raw).window.root;
    return root.reload.restore(root.pointer, bag) catch 0;
}

fn start(raw: *anyopaque, core: *ui_handle.Core) callconv(.c) void {
    hostOf(raw).onStart(.{ .core = core }) catch {};
}

fn setFrame(raw: *anyopaque, frame: *const screen.Frame) callconv(.c) void {
    hostOf(raw).window.frame = frame.*;
}

fn prepare(raw: *anyopaque, on: *const screen.Screen) callconv(.c) bool {
    hostOf(raw).prepare(on.*) catch return false;
    return true;
}

fn frameHookDue(raw: *anyopaque) callconv(.c) bool {
    return hostOf(raw).frameHookDue();
}

fn onFrame(raw: *anyopaque) callconv(.c) void {
    hostOf(raw).onFrame() catch {};
}

fn view(raw: *anyopaque, build: *const abi.Build, why: *abi.Failure) callconv(.c) bool {
    var v = ui.View(Event).root(build.staged, build.graph, build.diagnostic, .{
        .ctx = build.record_ctx,
        .record_fn = build.record,
    });
    hostOf(raw).view(&v) catch |err| {
        why.say(@errorName(err));
        return false;
    };
    return true;
}

fn needsRebuild(raw: *anyopaque) callconv(.c) bool {
    return hostOf(raw).consumeNeedsRebuild();
}

fn eventFrom(bytes: [*]const u8, len: usize) ?Event {
    if (len != @sizeOf(Event)) return null;
    return std.mem.bytesToValue(Event, bytes[0..@sizeOf(Event)]);
}

fn onAction(raw: *anyopaque, bytes: [*]const u8, len: usize) callconv(.c) bool {
    const event = eventFrom(bytes, len) orelse return false;
    hostOf(raw).onAction(event) catch return false;
    return true;
}

fn onPayload(
    raw: *anyopaque,
    bytes: [*]const u8,
    len: usize,
    kind: u64,
    value: *const anyopaque,
) callconv(.c) bool {
    const event = eventFrom(bytes, len) orelse return false;
    inline for (abi.payloads) |T| if (kind == abi.payloadKind(T)) {
        const sent: *const T = @ptrCast(@alignCast(value));
        const ready = event.withPayload(sent.*) orelse return false;
        hostOf(raw).onAction(ready) catch return false;
        return true;
    };
    return false;
}

fn onKey(raw: *anyopaque, key: *const ui.KeyEvent) callconv(.c) bool {
    return hostOf(raw).onKeyEvent(key.*) catch false;
}

fn onDrop(raw: *anyopaque, drop: *const types.OsDropEvent) callconv(.c) void {
    hostOf(raw).onDropEvent(drop.*) catch {};
}

fn onAppearance(raw: *anyopaque, appearance: *const os.Appearance) callconv(.c) void {
    hostOf(raw).onAppearanceChanged(appearance.*) catch {};
}

fn onOsEvent(raw: *anyopaque, event: *const os.Event) callconv(.c) bool {
    hostOf(raw).onOsEvent(event.*) catch return false;
    return true;
}

fn mayClose(raw: *anyopaque) callconv(.c) bool {
    return hostOf(raw).onCloseRequested() catch true;
}
