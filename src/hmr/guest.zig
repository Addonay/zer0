//! Comptime guest export adapter (`zer0.hmr.exportApp(MyApp, .{ ... })`).
//!
//! Generates the C-ABI `zer0_hmr_entry` symbol for a hot-reloadable shared
//! library with zero changes to normal `zer0` app authoring (`View(Action)`,
//! `Cell`, `Memo`, `onAction`, `onKeyEvent`, etc.).
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ui_ids = @import("../ui/ids.zig");
const ui_descriptor = @import("../ui/descriptor.zig");
const ui_errors = @import("../ui/errors.zig");
const ui_input = @import("../ui/input_router.zig");
const ui_view = @import("../ui/view.zig");
const ui_payload = @import("../ui/payload.zig");
const node_input = @import("../ui/node_input.zig");
const core_color = @import("../core/color.zig");
const abi = @import("abi.zig");
const state = @import("state.zig");
const ui_handle = @import("../app/ui_handle.zig");
const os_types = @import("../os/types.zig");

pub const WindowOptions = @import("../app/types.zig").WindowOptions;

fn writeErr(err: anyerror, buf: [*]u8, cap: usize, out_len: *usize) i32 {
    const msg = @errorName(err);
    const n = @min(msg.len, cap);
    if (n > 0) @memcpy(buf[0..n], msg[0..n]);
    out_len.* = n;
    return @backingInt(abi.StatusCode.err);
}

fn decodeAction(comptime Action: type, ptr: [*]const u8, len: usize) ?Action {
    // Only the action is undefined here, not whether there is one.
    if (@sizeOf(Action) == 0) return @as(Action, undefined);
    if (len < @sizeOf(Action)) return null;
    var act: Action = undefined;
    @memcpy(std.mem.asBytes(&act), ptr[0..@sizeOf(Action)]);
    return act;
}

/// Export `App` as a hot-reloadable `zer0` guest shared library.
/// Call inside a `comptime { ... }` block (typically gated on `builtin.output_mode == .Lib`).
pub fn exportApp(comptime App: type, comptime opts: WindowOptions) void {
    @export(&Guest(App, opts).entry, .{ .name = abi.ENTRY_SYMBOL });
}

/// `App` behind a table of functions, `Guest(App, opts).vtable`, so that one
/// host can run apps of any type. The documentation's demos use it too.
pub fn Guest(comptime App: type, comptime opts: WindowOptions) type {
    const Action = App.Action;
    comptime {
        if (@sizeOf(Action) > abi.OpaqueAction.max_bytes) {
            @compileError("App.Action exceeds HMR OpaqueAction max_bytes (64 bytes)");
        }
    }

    return struct {
        fn create(
            allocator: *const std.mem.Allocator,
            graph: *reactive.Graph,
            out_app: *?*anyopaque,
            err_buf: [*]u8,
            err_cap: usize,
            err_len: *usize,
        ) callconv(.c) i32 {
            err_len.* = 0;
            const alloc = allocator.*;
            const app_ptr = alloc.create(App) catch |err| return writeErr(err, err_buf, err_cap, err_len);
            app_ptr.* = if (@hasDecl(App, "initWith"))
                App.initWith(alloc, graph, {}) catch |err| {
                    alloc.destroy(app_ptr);
                    return writeErr(err, err_buf, err_cap, err_len);
                }
            else
                App.init(graph) catch |err| {
                    alloc.destroy(app_ptr);
                    return writeErr(err, err_buf, err_cap, err_len);
                };
            out_app.* = @ptrCast(app_ptr);
            return @backingInt(abi.StatusCode.ok);
        }

        fn destroy(allocator: *const std.mem.Allocator, raw_app: *anyopaque) callconv(.c) void {
            const alloc = allocator.*;
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            if (@hasDecl(App, "deinit")) {
                app_ptr.deinit();
            }
            alloc.destroy(app_ptr);
        }

        fn captureState(
            raw_app: *const anyopaque,
            graph: *reactive.Graph,
            bag: *state.StateBag,
        ) callconv(.c) i32 {
            const app_ptr: *const App = @ptrCast(@alignCast(raw_app));
            state.captureAppState(App, app_ptr, graph, bag) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn restoreState(
            raw_app: *anyopaque,
            graph: *reactive.Graph,
            bag: *const state.StateBag,
            out_restored: *usize,
        ) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            out_restored.* = state.restoreAppState(App, app_ptr, graph, bag) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn view(
            raw_app: *anyopaque,
            staged: *ui_descriptor.StagedTree,
            graph: *reactive.Graph,
            diag: *ui_errors.Diagnostic,
            rec_ctx: ?*anyopaque,
            rec_fn: ?abi.ActionRecordFn,
            err_buf: [*]u8,
            err_cap: usize,
            err_len: *usize,
        ) callconv(.c) i32 {
            err_len.* = 0;
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            var v = ui_view.View(Action).root(staged, graph, diag, .{
                .ctx = rec_ctx,
                .record_fn = rec_fn,
            });
            app_ptr.view(&v) catch |err| return writeErr(err, err_buf, err_cap, err_len);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onAction(raw_app: *anyopaque, ptr: [*]const u8, len: usize) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const act = decodeAction(Action, ptr, len) orelse return @backingInt(abi.StatusCode.err);
            app_ptr.onAction(act) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn deliver(app: *App, act: Action, value: anytype) !void {
            try app.onAction(ui_payload.withPayload(Action, act, value) orelse return error.ActionPayloadMismatch);
        }

        fn onTextChange(raw_app: *anyopaque, ptr: [*]const u8, len: usize, tptr: [*]const u8, tlen: usize) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const act = decodeAction(Action, ptr, len) orelse return @backingInt(abi.StatusCode.err);
            deliver(app_ptr, act, @as([]const u8, tptr[0..tlen])) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onValueChange(raw_app: *anyopaque, ptr: [*]const u8, len: usize, value: f32) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const act = decodeAction(Action, ptr, len) orelse return @backingInt(abi.StatusCode.err);
            deliver(app_ptr, act, value) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onNumberChange(raw_app: *anyopaque, ptr: [*]const u8, len: usize, value: f64) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const act = decodeAction(Action, ptr, len) orelse return @backingInt(abi.StatusCode.err);
            deliver(app_ptr, act, value) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onIndexChange(raw_app: *anyopaque, ptr: [*]const u8, len: usize, value: u32) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const act = decodeAction(Action, ptr, len) orelse return @backingInt(abi.StatusCode.err);
            deliver(app_ptr, act, value) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onPointerInfo(raw_app: *anyopaque, ptr: [*]const u8, len: usize, value: *const node_input.PointerInfo) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const act = decodeAction(Action, ptr, len) orelse return @backingInt(abi.StatusCode.err);
            deliver(app_ptr, act, value.*) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onListRange(raw_app: *anyopaque, ptr: [*]const u8, len: usize, value: *const @import("../ui/virtual_list.zig").ListRange) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const act = decodeAction(Action, ptr, len) orelse return @backingInt(abi.StatusCode.err);
            deliver(app_ptr, act, value.*) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onKeyInfo(raw_app: *anyopaque, ptr: [*]const u8, len: usize, value: *const node_input.KeyInfo) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const act = decodeAction(Action, ptr, len) orelse return @backingInt(abi.StatusCode.err);
            deliver(app_ptr, act, value.*) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onColorChange(raw_app: *anyopaque, ptr: [*]const u8, len: usize, value: *const [4]f32) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const act = decodeAction(Action, ptr, len) orelse return @backingInt(abi.StatusCode.err);
            deliver(app_ptr, act, core_color.Rgba.init(value[0], value[1], value[2], value[3])) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onStructChange(raw_app: *anyopaque, ptr: [*]const u8, len: usize, kind: u64, bytes: [*]const u8, bytes_len: usize) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const act = decodeAction(Action, ptr, len) orelse return @backingInt(abi.StatusCode.err);
            inline for (@import("../ui/widgets.zig").struct_payloads) |T| {
                if (kind == abi.payloadKind(T) and bytes_len == @sizeOf(T)) {
                    var value: T = undefined;
                    @memcpy(std.mem.asBytes(&value), bytes[0..@sizeOf(T)]);
                    deliver(app_ptr, act, value) catch return @backingInt(abi.StatusCode.err);
                    return @backingInt(abi.StatusCode.ok);
                }
            }
            return @backingInt(abi.StatusCode.err);
        }

        fn onDragEvent(raw_app: *anyopaque, ptr: [*]const u8, len: usize, ev: *const abi.HmrDragEvent) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const act = decodeAction(Action, ptr, len) orelse return @backingInt(abi.StatusCode.err);
            const DragType = @typeInfo(@TypeOf(App.onDragEvent)).@"fn".param_types[2].?;
            const typed: DragType = .{
                .phase = @fromBackingInt(@intCast(ev.phase)),
                .gesture_id = ev.gesture_id,
                .total_dx = ev.total_dx,
                .total_dy = ev.total_dy,
                .dx = ev.dx,
                .dy = ev.dy,
                .velocity_x = ev.velocity_x,
                .velocity_y = ev.velocity_y,
                .stop = if (ev.stop >= 0) @intCast(ev.stop) else null,
            };
            app_ptr.onDragEvent(act, typed) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onKeyEvent(raw_app: *anyopaque, ev: *const ui_input.KeyEvent, out_handled: *bool) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            out_handled.* = app_ptr.onKeyEvent(ev.*) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onAuxButton(raw_app: *anyopaque, button: u8, down: bool) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            app_ptr.onAuxButton(button, down) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onMiddleClick(raw_app: *anyopaque, slot: u32, gen: u32) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            app_ptr.onMiddleClick(ui_ids.MountId.init(slot, gen)) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onSystemThemeChanged(raw_app: *anyopaque, raw_theme: u8) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            app_ptr.onSystemThemeChanged(@fromBackingInt(@intCast(raw_theme))) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onAppearanceChanged(raw_app: *anyopaque, a: *const abi.HmrAppearance) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const Appearance = @typeInfo(@TypeOf(App.onAppearanceChanged)).@"fn".param_types[1].?;
            const typed: Appearance = .{
                .theme = @fromBackingInt(@intCast(a.theme)),
                .accent = if (a.has_accent) a.accent else null,
                .high_contrast = a.high_contrast,
                .reduce_motion = a.reduce_motion,
                .reduce_transparency = a.reduce_transparency,
                .text_scale = a.text_scale,
            };
            app_ptr.onAppearanceChanged(typed) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onPenEvent(raw_app: *anyopaque, ev: *const abi.HmrPenEvent) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const PenType = @typeInfo(@TypeOf(App.onPenEvent)).@"fn".param_types[1].?;
            const typed: PenType = .{
                .pen = ev.pen_id,
                .tool = @fromBackingInt(@intCast(ev.tool)),
                .phase = @fromBackingInt(@intCast(ev.kind)),
                .x = ev.x,
                .y = ev.y,
                .pressure = ev.pressure,
                .tilt_x = ev.tilt_x,
                .tilt_y = ev.tilt_y,
                .rotation = ev.rotation,
                .distance = ev.distance,
                .button = ev.button,
            };
            app_ptr.onPenEvent(typed) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onDropEvent(raw_app: *anyopaque, kind: u8, x: f32, y: f32, pptr: [*]const u8, plen: usize) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const DropType = @typeInfo(@TypeOf(App.onDropEvent)).@"fn".param_types[1].?;
            const ev: DropType = switch (kind) {
                0 => .begin,
                1 => .{ .position = core.geometry.Point.init(x, y) },
                2 => .{ .file = pptr[0..plen] },
                3 => .{ .text = pptr[0..plen] },
                else => .end,
            };
            app_ptr.onDropEvent(ev) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onTouchEvent(raw_app: *anyopaque, id: u8, kind: u8, x: f32, y: f32) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const TouchType = @typeInfo(@TypeOf(App.onTouchEvent)).@"fn".param_types[1].?;
            const ev: TouchType = .{
                .id = id,
                .kind = @fromBackingInt(@intCast(kind)),
                .position = core.geometry.Point.init(x, y),
            };
            app_ptr.onTouchEvent(ev) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onGestureEvent(raw_app: *anyopaque, kind: u8, value: f32) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const GestType = @typeInfo(@TypeOf(App.onGestureEvent)).@"fn".param_types[1].?;
            const ev: GestType = switch (kind) {
                0 => .{ .zoom = value },
                1 => .{ .rotate = value },
                2 => .commit,
                else => .cancel,
            };
            app_ptr.onGestureEvent(ev) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onStart(raw_app: *anyopaque, core_ptr: *ui_handle.Core) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            app_ptr.onStart(ui_handle.Ui(Action){ .core = core_ptr }) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        fn onOsEvent(raw_app: *anyopaque, event: *const os_types.Event) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            app_ptr.onOsEvent(event.*) catch return @backingInt(abi.StatusCode.err);
            return @backingInt(abi.StatusCode.ok);
        }

        pub const vtable: abi.GuestVTable = .{
            .abi_version = abi.ABI_VERSION,
            .abi_hash = abi.abi_hash,
            .app_schema_hash = state.appSchemaHash(App),
            .action_size = @sizeOf(Action),
            .window_hints = .{
                .title_ptr = opts.title.ptr,
                .title_len = opts.title.len,
                .width = opts.width,
                .height = opts.height,
                .transparent = opts.transparent,
                .custom_chrome = opts.custom_chrome,
                .escape_quits = opts.escape_quits,
                .clear_r = opts.clear_color.r,
                .clear_g = opts.clear_color.g,
                .clear_b = opts.clear_color.b,
                .clear_a = opts.clear_color.a,
            },
            .create = create,
            .destroy = destroy,
            .capture_state = captureState,
            .restore_state = restoreState,
            .view = view,
            .on_action = onAction,
            .on_text_change = onTextChange,
            .on_value_change = onValueChange,
            .on_number_change = onNumberChange,
            .on_color_change = onColorChange,
            .on_index_change = onIndexChange,
            .on_pointer_info = onPointerInfo,
            .on_key_info = onKeyInfo,
            .on_list_range = onListRange,
            .on_drag_event = if (@hasDecl(App, "onDragEvent")) onDragEvent else null,
            .on_struct_change = onStructChange,
            .on_key_event = if (@hasDecl(App, "onKeyEvent")) onKeyEvent else null,
            .on_aux_button = if (@hasDecl(App, "onAuxButton")) onAuxButton else null,
            .on_middle_click = if (@hasDecl(App, "onMiddleClick")) onMiddleClick else null,
            .on_system_theme_changed = if (@hasDecl(App, "onSystemThemeChanged")) onSystemThemeChanged else null,
            .on_appearance_changed = if (@hasDecl(App, "onAppearanceChanged")) onAppearanceChanged else null,
            .on_pen_event = if (@hasDecl(App, "onPenEvent")) onPenEvent else null,
            .on_drop_event = if (@hasDecl(App, "onDropEvent")) onDropEvent else null,
            .on_touch_event = if (@hasDecl(App, "onTouchEvent")) onTouchEvent else null,
            .on_gesture_event = if (@hasDecl(App, "onGestureEvent")) onGestureEvent else null,
            .on_start = if (@hasDecl(App, "onStart")) onStart else null,
            .on_os_event = if (@hasDecl(App, "onOsEvent")) onOsEvent else null,
        };

        fn entry() callconv(.c) *const abi.GuestVTable {
            return &vtable;
        }
    };
}

test "an action type with a single value is still an action" {
    const One = enum { press };
    try std.testing.expectEqual(@as(?One, .press), decodeAction(One, &[0]u8{}, 0));
}
