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
const abi = @import("abi.zig");
const state = @import("state.zig");

pub const ExportOptions = struct {
    title: []const u8 = "zer0 HMR",
    width: u16 = 960,
    height: u16 = 680,
    transparent: bool = false,
    custom_chrome: bool = false,
    escape_quits: bool = true,
    clear_r: f32 = 0.014,
    clear_g: f32 = 0.017,
    clear_b: f32 = 0.026,
    clear_a: f32 = 1.0,
};

fn writeErr(err: anyerror, buf: [*]u8, cap: usize, out_len: *usize) i32 {
    const msg = @errorName(err);
    const n = @min(msg.len, cap);
    if (n > 0) @memcpy(buf[0..n], msg[0..n]);
    out_len.* = n;
    return @intFromEnum(abi.StatusCode.err);
}

fn decodeAction(comptime Action: type, ptr: [*]const u8, len: usize) ?Action {
    if (@sizeOf(Action) == 0) return undefined;
    if (len < @sizeOf(Action)) return null;
    var act: Action = undefined;
    @memcpy(std.mem.asBytes(&act), ptr[0..@sizeOf(Action)]);
    return act;
}

/// Export `App` as a hot-reloadable `zer0` guest shared library.
/// Call inside a `comptime { ... }` block (typically gated on `builtin.output_mode == .Lib`).
pub fn exportApp(comptime App: type, comptime opts: ExportOptions) void {
    const Action = App.Action;
    comptime {
        if (@sizeOf(Action) > abi.OpaqueAction.max_bytes) {
            @compileError("App.Action exceeds HMR OpaqueAction max_bytes (64 bytes)");
        }
    }

    const Impl = struct {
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
            return @intFromEnum(abi.StatusCode.ok);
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
            state.captureAppState(App, app_ptr, graph, bag) catch return @intFromEnum(abi.StatusCode.err);
            return @intFromEnum(abi.StatusCode.ok);
        }

        fn restoreState(
            raw_app: *anyopaque,
            graph: *reactive.Graph,
            bag: *const state.StateBag,
            out_restored: *usize,
        ) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            out_restored.* = state.restoreAppState(App, app_ptr, graph, bag) catch return @intFromEnum(abi.StatusCode.err);
            return @intFromEnum(abi.StatusCode.ok);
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
            return @intFromEnum(abi.StatusCode.ok);
        }

        fn onAction(raw_app: *anyopaque, ptr: [*]const u8, len: usize) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const act = decodeAction(Action, ptr, len) orelse return @intFromEnum(abi.StatusCode.err);
            app_ptr.onAction(act) catch return @intFromEnum(abi.StatusCode.err);
            return @intFromEnum(abi.StatusCode.ok);
        }

        fn onTextChange(raw_app: *anyopaque, ptr: [*]const u8, len: usize, tptr: [*]const u8, tlen: usize) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const act = decodeAction(Action, ptr, len) orelse return @intFromEnum(abi.StatusCode.err);
            app_ptr.onTextChange(act, tptr[0..tlen]) catch return @intFromEnum(abi.StatusCode.err);
            return @intFromEnum(abi.StatusCode.ok);
        }

        fn onValueChange(raw_app: *anyopaque, ptr: [*]const u8, len: usize, value: f32) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const act = decodeAction(Action, ptr, len) orelse return @intFromEnum(abi.StatusCode.err);
            app_ptr.onValueChange(act, value) catch return @intFromEnum(abi.StatusCode.err);
            return @intFromEnum(abi.StatusCode.ok);
        }

        fn onDragEvent(raw_app: *anyopaque, ptr: [*]const u8, len: usize, ev: *const abi.HmrDragEvent) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const act = decodeAction(Action, ptr, len) orelse return @intFromEnum(abi.StatusCode.err);
            const DragType = @typeInfo(@TypeOf(App.onDragEvent)).@"fn".param_types[2];
            const typed: DragType = .{
                .phase = @enumFromInt(ev.phase),
                .gesture_id = ev.gesture_id,
                .total_dx = ev.total_dx,
                .total_dy = ev.total_dy,
                .dx = ev.dx,
                .dy = ev.dy,
            };
            app_ptr.onDragEvent(act, typed) catch return @intFromEnum(abi.StatusCode.err);
            return @intFromEnum(abi.StatusCode.ok);
        }

        fn onKeyEvent(raw_app: *anyopaque, ev: *const ui_input.KeyEvent, out_handled: *bool) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            out_handled.* = app_ptr.onKeyEvent(ev.*) catch return @intFromEnum(abi.StatusCode.err);
            return @intFromEnum(abi.StatusCode.ok);
        }

        fn onAuxButton(raw_app: *anyopaque, button: u8, down: bool) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            app_ptr.onAuxButton(button, down) catch return @intFromEnum(abi.StatusCode.err);
            return @intFromEnum(abi.StatusCode.ok);
        }

        fn onMiddleClick(raw_app: *anyopaque, slot: u32, gen: u32) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            app_ptr.onMiddleClick(ui_ids.MountId.init(slot, gen)) catch return @intFromEnum(abi.StatusCode.err);
            return @intFromEnum(abi.StatusCode.ok);
        }

        fn onSystemThemeChanged(raw_app: *anyopaque, raw_theme: u8) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            app_ptr.onSystemThemeChanged(@enumFromInt(raw_theme)) catch return @intFromEnum(abi.StatusCode.err);
            return @intFromEnum(abi.StatusCode.ok);
        }

        fn onPenEvent(raw_app: *anyopaque, ev: *const abi.HmrPenEvent) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const PenType = @typeInfo(@TypeOf(App.onPenEvent)).@"fn".param_types[1];
            const typed: PenType = .{
                .pen_id = ev.pen_id,
                .tool = @enumFromInt(ev.tool),
                .kind = @enumFromInt(ev.kind),
                .x = ev.x,
                .y = ev.y,
                .pressure = ev.pressure,
                .tilt_x = ev.tilt_x,
                .tilt_y = ev.tilt_y,
                .rotation = ev.rotation,
                .distance = ev.distance,
                .button = ev.button,
                .in_proximity = ev.in_proximity,
                .tip_down = ev.tip_down,
                .eraser = ev.eraser,
            };
            app_ptr.onPenEvent(typed) catch return @intFromEnum(abi.StatusCode.err);
            return @intFromEnum(abi.StatusCode.ok);
        }

        fn onDropEvent(raw_app: *anyopaque, kind: u8, x: f32, y: f32, pptr: [*]const u8, plen: usize) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const DropType = @typeInfo(@TypeOf(App.onDropEvent)).@"fn".param_types[1];
            const ev: DropType = switch (kind) {
                0 => .begin,
                1 => .{ .position = core.geometry.Point.init(x, y) },
                2 => .{ .file = pptr[0..plen] },
                3 => .{ .text = pptr[0..plen] },
                else => .end,
            };
            app_ptr.onDropEvent(ev) catch return @intFromEnum(abi.StatusCode.err);
            return @intFromEnum(abi.StatusCode.ok);
        }

        fn onTouchEvent(raw_app: *anyopaque, id: u8, kind: u8, x: f32, y: f32) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const TouchType = @typeInfo(@TypeOf(App.onTouchEvent)).@"fn".param_types[1];
            const ev: TouchType = .{
                .id = id,
                .kind = @enumFromInt(kind),
                .position = core.geometry.Point.init(x, y),
            };
            app_ptr.onTouchEvent(ev) catch return @intFromEnum(abi.StatusCode.err);
            return @intFromEnum(abi.StatusCode.ok);
        }

        fn onGestureEvent(raw_app: *anyopaque, kind: u8, value: f32) callconv(.c) i32 {
            const app_ptr: *App = @ptrCast(@alignCast(raw_app));
            const GestType = @typeInfo(@TypeOf(App.onGestureEvent)).@"fn".param_types[1];
            const ev: GestType = switch (kind) {
                0 => .{ .zoom = value },
                1 => .{ .rotate = value },
                2 => .commit,
                else => .cancel,
            };
            app_ptr.onGestureEvent(ev) catch return @intFromEnum(abi.StatusCode.err);
            return @intFromEnum(abi.StatusCode.ok);
        }

        const vtable: abi.GuestVTable = .{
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
                .clear_r = opts.clear_r,
                .clear_g = opts.clear_g,
                .clear_b = opts.clear_b,
                .clear_a = opts.clear_a,
            },
            .create = create,
            .destroy = destroy,
            .capture_state = captureState,
            .restore_state = restoreState,
            .view = view,
            .on_action = onAction,
            .on_text_change = if (@hasDecl(App, "onTextChange")) onTextChange else null,
            .on_value_change = if (@hasDecl(App, "onValueChange")) onValueChange else null,
            .on_drag_event = if (@hasDecl(App, "onDragEvent")) onDragEvent else null,
            .on_key_event = if (@hasDecl(App, "onKeyEvent")) onKeyEvent else null,
            .on_aux_button = if (@hasDecl(App, "onAuxButton")) onAuxButton else null,
            .on_middle_click = if (@hasDecl(App, "onMiddleClick")) onMiddleClick else null,
            .on_system_theme_changed = if (@hasDecl(App, "onSystemThemeChanged")) onSystemThemeChanged else null,
            .on_pen_event = if (@hasDecl(App, "onPenEvent")) onPenEvent else null,
            .on_drop_event = if (@hasDecl(App, "onDropEvent")) onDropEvent else null,
            .on_touch_event = if (@hasDecl(App, "onTouchEvent")) onTouchEvent else null,
            .on_gesture_event = if (@hasDecl(App, "onGestureEvent")) onGestureEvent else null,
        };

        fn entry() callconv(.c) *const abi.GuestVTable {
            return &vtable;
        }
    };

    @export(&Impl.entry, .{ .name = abi.ENTRY_SYMBOL });
}
