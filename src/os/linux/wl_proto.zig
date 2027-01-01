//! The Wayland wire layer of zer0.os: the libwayland-client and libxkbcommon
//! entry points the backend uses, loaded with dlopen, and every protocol
//! interface it speaks, generated at comptime from one line per interface.
//!
//! An interface line lists requests and events as `name:signature` in opcode
//! order, with libwayland's signature letters (`i u f s o n a h`, `?` for
//! nullable, a leading digit for the version that added the message). `n[x]`
//! names the interface of a new object. From that line `Protocol` builds the
//! `wl_interface` table libwayland marshals with, `Req` and `Ev` enums for
//! opcodes, and a typed `Object` handle, so `call(surface, .commit, .{})` is
//! checked against the protocol at compile time. Events arrive through one
//! dispatcher per object kind (`wl_proxy_add_dispatcher`) as an opcode and an
//! argument array, so no per-event C callbacks are needed.
//!
//! Signatures were taken from the protocol XML (wayland-protocols, MIT).
const std = @import("std");
const sys = @import("sys.zig");

const ns = @This();

pub const Proxy = opaque {};

pub const Interface = extern struct {
    name: [*:0]const u8,
    version: c_int,
    method_count: c_int,
    methods: [*]const Message,
    event_count: c_int,
    events: [*]const Message,
};

pub const Message = extern struct {
    name: [*:0]const u8,
    signature: [*:0]const u8,
    types: [*]const ?*const Interface,
};

pub const Array = extern struct { size: usize, alloc: usize, data: ?[*]u8 };

pub const Arg = extern union {
    i: i32,
    u: u32,
    f: i32,
    s: ?[*:0]const u8,
    o: ?*Proxy,
    a: ?*Array,
    h: i32,
};

pub fn fixed(a: Arg) f32 {
    return @floatCast(@as(f64, @floatFromInt(a.f)) / 256.0);
}

pub fn str(a: Arg) []const u8 {
    return if (a.s) |s| std.mem.span(s) else "";
}

const Dispatcher = *const fn (?*const anyopaque, ?*anyopaque, u32, ?*const Message, ?[*]Arg) callconv(.c) c_int;

pub const Client = struct {
    wl_display_connect: *const fn (?[*:0]const u8) callconv(.c) ?*wl_display.Object,
    wl_display_disconnect: *const fn (*wl_display.Object) callconv(.c) void,
    wl_display_get_fd: *const fn (*wl_display.Object) callconv(.c) c_int,
    wl_display_flush: *const fn (*wl_display.Object) callconv(.c) c_int,
    wl_display_prepare_read: *const fn (*wl_display.Object) callconv(.c) c_int,
    wl_display_read_events: *const fn (*wl_display.Object) callconv(.c) c_int,
    wl_display_cancel_read: *const fn (*wl_display.Object) callconv(.c) void,
    wl_display_dispatch_pending: *const fn (*wl_display.Object) callconv(.c) c_int,
    wl_display_roundtrip: *const fn (*wl_display.Object) callconv(.c) c_int,
    wl_proxy_marshal_array_flags: *const fn (*Proxy, u32, ?*const Interface, u32, u32, [*]Arg) callconv(.c) ?*Proxy,
    wl_proxy_add_dispatcher: *const fn (*Proxy, Dispatcher, ?*const anyopaque, ?*anyopaque) callconv(.c) c_int,
    wl_proxy_destroy: *const fn (*Proxy) callconv(.c) void,
    wl_proxy_get_version: *const fn (*Proxy) callconv(.c) u32,
    wl_proxy_get_user_data: *const fn (*Proxy) callconv(.c) ?*anyopaque,
};

pub const XkbContext = opaque {};
pub const XkbKeymap = opaque {};
pub const XkbState = opaque {};
pub const XkbComposeTable = opaque {};
pub const XkbComposeState = opaque {};

pub const Xkb = struct {
    xkb_context_new: *const fn (c_int) callconv(.c) ?*XkbContext,
    xkb_context_unref: *const fn (*XkbContext) callconv(.c) void,
    xkb_keymap_new_from_buffer: *const fn (*XkbContext, [*]const u8, usize, c_int, c_int) callconv(.c) ?*XkbKeymap,
    xkb_keymap_unref: *const fn (*XkbKeymap) callconv(.c) void,
    xkb_keymap_mod_get_index: *const fn (*XkbKeymap, [*:0]const u8) callconv(.c) u32,
    xkb_keymap_key_repeats: *const fn (*XkbKeymap, u32) callconv(.c) c_int,
    xkb_state_new: *const fn (*XkbKeymap) callconv(.c) ?*XkbState,
    xkb_state_unref: *const fn (*XkbState) callconv(.c) void,
    xkb_state_update_mask: *const fn (*XkbState, u32, u32, u32, u32, u32, u32) callconv(.c) c_int,
    xkb_state_key_get_one_sym: *const fn (*XkbState, u32) callconv(.c) u32,
    xkb_state_key_get_utf8: *const fn (*XkbState, u32, [*]u8, usize) callconv(.c) c_int,
    xkb_state_mod_index_is_active: *const fn (*XkbState, u32, c_int) callconv(.c) c_int,
    xkb_compose_table_new_from_locale: ?*const fn (*XkbContext, [*:0]const u8, c_int) callconv(.c) ?*XkbComposeTable,
    xkb_compose_table_unref: ?*const fn (*XkbComposeTable) callconv(.c) void,
    xkb_compose_state_new: ?*const fn (*XkbComposeTable, c_int) callconv(.c) ?*XkbComposeState,
    xkb_compose_state_unref: ?*const fn (*XkbComposeState) callconv(.c) void,
    xkb_compose_state_feed: ?*const fn (*XkbComposeState, u32) callconv(.c) c_int,
    xkb_compose_state_reset: ?*const fn (*XkbComposeState) callconv(.c) void,
    xkb_compose_state_get_status: ?*const fn (*XkbComposeState) callconv(.c) c_int,
    xkb_compose_state_get_utf8: ?*const fn (*XkbComposeState, [*]u8, usize) callconv(.c) c_int,
};

/// Process-wide entry points, filled by `load`. libwayland and xkbcommon stay
/// loaded once opened; reopening only bumps their reference counts.
pub var c: Client = undefined;
pub var xkb: Xkb = undefined;

pub fn load() bool {
    const wl = sys.Lib.open(&.{ "libwayland-client.so.0", "libwayland-client.so" }) orelse return false;
    const kb = sys.Lib.open(&.{ "libxkbcommon.so.0", "libxkbcommon.so" }) orelse return false;
    return wl.load(&c) and kb.load(&xkb);
}

// ---- generated interfaces ------------------------------------------------

const Parsed = struct {
    name: [:0]const u8,
    sig: [:0]const u8,
    /// Interface name per argument, "" when untyped.
    types: []const []const u8,
};

fn parse(comptime spec: []const u8) []const Parsed {
    comptime {
        @setEvalBranchQuota(100_000);
        var list: []const Parsed = &.{};
        var it = std.mem.tokenizeScalar(u8, spec, ' ');
        while (it.next()) |tok| {
            const colon = std.mem.indexOfScalar(u8, tok, ':').?;
            var sig: []const u8 = "";
            var types: []const []const u8 = &.{};
            var i = colon + 1;
            while (i < tok.len) : (i += 1) {
                if (tok[i] == '[') {
                    const end = std.mem.indexOfScalarPos(u8, tok, i, ']').?;
                    types = types[0 .. types.len - 1] ++ &[_][]const u8{tok[i + 1 .. end]};
                    i = end;
                    continue;
                }
                sig = sig ++ &[_]u8{tok[i]};
                if (std.mem.indexOfScalar(u8, "iufsonah", tok[i]) != null) types = types ++ &[_][]const u8{""};
            }
            list = list ++ &[_]Parsed{.{
                .name = std.fmt.comptimePrint("{s}", .{tok[0..colon]}),
                .sig = std.fmt.comptimePrint("{s}", .{sig}),
                .types = types,
            }};
        }
        return list;
    }
}

fn messages(comptime Ns: type, comptime spec: []const u8) []const Message {
    comptime {
        var out: []const Message = &.{};
        for (parse(spec)) |p| {
            var types: [@max(1, p.types.len)]?*const Interface = @splat(null);
            for (p.types, 0..) |t, k| {
                if (t.len > 0) types[k] = &@field(Ns, t).interface;
            }
            const final = types;
            out = out ++ &[_]Message{.{ .name = p.name, .signature = p.sig, .types = &final }};
        }
        return out;
    }
}

fn Opcodes(comptime spec: []const u8) type {
    const ps = parse(spec);
    var names: [ps.len][]const u8 = undefined;
    for (ps, 0..) |p, k| names[k] = p.name;
    return @Enum(u16, .exhaustive, &names, &std.simd.iota(u16, ps.len));
}

pub fn Protocol(comptime name: [:0]const u8, comptime max: u32, comptime requests: []const u8, comptime events: []const u8) type {
    return ProtocolIn(ns, name, max, requests, events);
}

/// A protocol whose `n[x]` names resolve in `Ns`, for interfaces defined
/// outside this file.
pub fn ProtocolIn(comptime Ns: type, comptime name: [:0]const u8, comptime max: u32, comptime requests: []const u8, comptime events: []const u8) type {
    return struct {
        const Self = @This();
        pub const namespace = Ns;
        pub const max_version = max;
        pub const request_spec = requests;
        pub const Req = Opcodes(requests);
        pub const Ev = Opcodes(events);
        pub const interface: Interface = .{
            .name = name,
            .version = max,
            .method_count = parse(requests).len,
            .methods = messages(Ns, requests).ptr,
            .event_count = parse(events).len,
            .events = messages(Ns, events).ptr,
        };
        /// Typed handle for a live proxy of this interface.
        pub const Object = opaque {
            pub const protocol = Self;
        };
    };
}

pub fn ProtocolOf(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .pointer => |p| p.child.protocol,
        .optional => |o| ProtocolOf(o.child),
        else => @compileError("not a protocol object: " ++ @typeName(T)),
    };
}

/// The interface a request's new object gets.
fn NewOf(comptime P: type, comptime req: P.Req) type {
    const p = parse(P.request_spec)[@backingInt(req)];
    for (p.types) |t| if (t.len > 0) return @field(P.namespace, t);
    @compileError("request has no typed new_id: " ++ p.name);
}

pub fn proxy(obj: anytype) *Proxy {
    return @ptrCast(obj);
}

fn optProxy(obj: anytype) ?*Proxy {
    return switch (@typeInfo(@TypeOf(obj))) {
        .null => null,
        .optional => if (obj) |o| @ptrCast(o) else null,
        else => @ptrCast(obj),
    };
}

fn cstrArg(v: anytype) ?[*:0]const u8 {
    return switch (@typeInfo(@TypeOf(v))) {
        .null => null,
        .optional => if (v) |x| cstrArg(x) else null,
        .pointer => |p| if (p.size == .slice) v.ptr else v,
        else => @compileError("not a C string: " ++ @typeName(@TypeOf(v))),
    };
}

fn marshal(p: *Proxy, comptime P: type, comptime req: P.Req, new: ?*const Interface, args: anytype, flags: u32) ?*Proxy {
    const m = comptime parse(P.request_spec)[@backingInt(req)];
    var buf: [@max(1, m.types.len)]Arg = undefined;
    comptime var slot = 0;
    comptime var next = 0;
    inline for (m.sig) |ch| {
        switch (ch) {
            'n' => buf[slot] = .{ .o = null },
            'i' => buf[slot] = .{ .i = @intCast(args[next]) },
            'u' => buf[slot] = .{ .u = @intCast(args[next]) },
            'f' => buf[slot] = .{ .f = @intFromFloat(@round(@as(f64, args[next]) * 256.0)) },
            's' => buf[slot] = .{ .s = cstrArg(args[next]) },
            'o' => buf[slot] = .{ .o = optProxy(args[next]) },
            'h' => buf[slot] = .{ .h = args[next] },
            else => continue,
        }
        if (ch != 'n') next += 1;
        slot += 1;
    }
    comptime std.debug.assert(next == args.len);
    return c.wl_proxy_marshal_array_flags(p, @backingInt(req), new, c.wl_proxy_get_version(p), flags, &buf);
}

/// Send a request that creates nothing.
pub fn call(obj: anytype, comptime req: ProtocolOf(@TypeOf(obj)).Req, args: anytype) void {
    _ = marshal(proxy(obj), ProtocolOf(@TypeOf(obj)), req, null, args, 0);
}

/// Send a destructor request and free the proxy.
pub fn destroy(obj: anytype, comptime req: ProtocolOf(@TypeOf(obj)).Req) void {
    _ = marshal(proxy(obj), ProtocolOf(@TypeOf(obj)), req, null, .{}, 1);
}

/// Send a request that creates an object; the new proxy has the parent's version.
pub fn create(obj: anytype, comptime req: ProtocolOf(@TypeOf(obj)).Req, args: anytype) ?*NewOf(ProtocolOf(@TypeOf(obj)), req).Object {
    const New = NewOf(ProtocolOf(@TypeOf(obj)), req);
    return @ptrCast(marshal(proxy(obj), ProtocolOf(@TypeOf(obj)), req, &New.interface, args, 0));
}

/// Free a proxy whose interface has no destructor request.
pub fn release(obj: anytype) void {
    c.wl_proxy_destroy(proxy(obj));
}

pub fn version(obj: anytype) u32 {
    return c.wl_proxy_get_version(proxy(obj));
}

pub fn bind(registry: *wl_registry.Object, name: u32, comptime P: type, server_version: u32) ?*P.Object {
    const v = @min(server_version, P.max_version);
    var args = [_]Arg{ .{ .u = name }, .{ .s = P.interface.name }, .{ .u = v }, .{ .o = null } };
    return @ptrCast(c.wl_proxy_marshal_array_flags(proxy(registry), 0, &P.interface, v, 0, &args));
}

/// Route `obj`'s events to `handler(ctx, obj, event, args)`.
pub fn listen(obj: anytype, ctx: anytype, comptime handler: anytype) void {
    const Obj = @TypeOf(obj);
    const Ctx = @TypeOf(ctx);
    const S = struct {
        fn dispatch(_: ?*const anyopaque, target: ?*anyopaque, opcode: u32, _: ?*const Message, args: ?[*]Arg) callconv(.c) c_int {
            const p: *Proxy = @ptrCast(target.?);
            const data = c.wl_proxy_get_user_data(p) orelse return 0;
            handler(@as(Ctx, @ptrCast(@alignCast(data))), @as(Obj, @ptrCast(p)), @as(ProtocolOf(Obj).Ev, @fromBackingInt(@intCast(opcode))), args.?);
            return 0;
        }
    };
    _ = c.wl_proxy_add_dispatcher(proxy(obj), &S.dispatch, null, @ptrCast(ctx));
}

/// Accept and ignore every event of `obj`, keeping any objects its events
/// create (tablet pads announce groups, rings and strips) on `list` so
/// they can be freed later.
pub fn adopt(obj: *Proxy, list: *std.ArrayList(*Proxy), allocator: std.mem.Allocator) void {
    const S = struct {
        fn dispatch(_: ?*const anyopaque, target: ?*anyopaque, _: u32, msg: ?*const Message, args: ?[*]Arg) callconv(.c) c_int {
            const l: *std.ArrayList(*Proxy) = @ptrCast(@alignCast(c.wl_proxy_get_user_data(@ptrCast(target.?)) orelse return 0));
            var slot: usize = 0;
            for (std.mem.span(msg.?.signature)) |ch| {
                if (std.mem.indexOfScalar(u8, "iufsonah", ch) == null) continue;
                if (ch == 'n') if (args.?[slot].o) |child| {
                    if (l.items.len < l.capacity) {
                        l.appendAssumeCapacity(child);
                        _ = c.wl_proxy_add_dispatcher(child, &dispatch, null, l);
                    } else c.wl_proxy_destroy(child);
                };
                slot += 1;
            }
            return 0;
        }
    };
    list.ensureUnusedCapacity(allocator, 32) catch {};
    _ = c.wl_proxy_add_dispatcher(obj, &S.dispatch, null, list);
}

// ---- protocols -----------------------------------------------------------

const I = Protocol;

pub const wl_display = I("wl_display", 1, "sync:n[wl_callback] get_registry:n[wl_registry]", "error:ous delete_id:u");
pub const wl_registry = I("wl_registry", 1, "bind:usun", "global:usu global_remove:u");
pub const wl_callback = I("wl_callback", 1, "", "done:u");
pub const wl_compositor = I("wl_compositor", 6, "create_surface:n[wl_surface] create_region:n[wl_region]", "");
pub const wl_shm_pool = I("wl_shm_pool", 1, "create_buffer:n[wl_buffer]iiiiu destroy: resize:i", "");
pub const wl_shm = I("wl_shm", 1, "create_pool:n[wl_shm_pool]hi", "format:u");
pub const wl_buffer = I("wl_buffer", 1, "destroy:", "release:");
pub const wl_data_offer = I("wl_data_offer", 3, "accept:u?s receive:sh destroy: finish:3 set_actions:3uu", "offer:s source_actions:3u action:3u");
pub const wl_data_source = I("wl_data_source", 3, "offer:s destroy: set_actions:3u", "target:?s send:sh cancelled: dnd_drop_performed:3 dnd_finished:3 action:3u");
pub const wl_data_device = I("wl_data_device", 3, "start_drag:?oo?ou set_selection:?ou release:2", "data_offer:n[wl_data_offer] enter:uoff?o leave: motion:uff drop: selection:?o");
pub const wl_data_device_manager = I("wl_data_device_manager", 3, "create_data_source:n[wl_data_source] get_data_device:n[wl_data_device]o", "");
pub const wl_seat = I("wl_seat", 9, "get_pointer:n[wl_pointer] get_keyboard:n[wl_keyboard] get_touch:n[wl_touch] release:5", "capabilities:u name:2s");
pub const wl_pointer = I("wl_pointer", 9, "set_cursor:u?oii release:3", "enter:uoff leave:uo motion:uff button:uuuu axis:uuf frame:5 axis_source:5u axis_stop:5uu axis_discrete:5ui axis_value120:8ui axis_relative_direction:9uu");
pub const wl_keyboard = I("wl_keyboard", 9, "release:3", "keymap:uhu enter:uoa leave:uo key:uuuu modifiers:uuuuu repeat_info:4ii");
pub const wl_touch = I("wl_touch", 9, "release:3", "down:uuoiff up:uui motion:uiff frame: cancel: shape:6iff orientation:6if");
pub const wl_output = I("wl_output", 4, "release:3", "geometry:iiiiissi mode:uiii done:2 scale:2i name:4s description:4s");
pub const wl_region = I("wl_region", 1, "destroy: add:iiii subtract:iiii", "");
pub const wl_surface = I("wl_surface", 6, "destroy: attach:?oii damage:iiii frame:n[wl_callback] set_opaque_region:?o set_input_region:?o commit: set_buffer_transform:2i set_buffer_scale:3i damage_buffer:4iiii offset:5ii", "enter:o leave:o preferred_buffer_scale:6i preferred_buffer_transform:6u");
pub const xdg_wm_base = I("xdg_wm_base", 6, "destroy: create_positioner:n get_xdg_surface:n[xdg_surface]o pong:u", "ping:u");
pub const xdg_surface = I("xdg_surface", 6, "destroy: get_toplevel:n[xdg_toplevel] get_popup:n?oo set_window_geometry:iiii ack_configure:u", "configure:u");
pub const xdg_toplevel = I("xdg_toplevel", 6, "destroy: set_parent:?o set_title:s set_app_id:s show_window_menu:ouii move:ou resize:ouu set_max_size:ii set_min_size:ii set_maximized: unset_maximized: set_fullscreen:?o unset_fullscreen: set_minimized:", "configure:iia close: configure_bounds:4ii wm_capabilities:5a");
pub const zxdg_decoration_manager_v1 = I("zxdg_decoration_manager_v1", 1, "destroy: get_toplevel_decoration:n[zxdg_toplevel_decoration_v1]o", "");
pub const zxdg_toplevel_decoration_v1 = I("zxdg_toplevel_decoration_v1", 1, "destroy: set_mode:u unset_mode:", "configure:u");
pub const wp_viewporter = I("wp_viewporter", 1, "destroy: get_viewport:n[wp_viewport]o", "");
pub const wp_viewport = I("wp_viewport", 1, "destroy: set_source:ffff set_destination:ii", "");
pub const wp_fractional_scale_manager_v1 = I("wp_fractional_scale_manager_v1", 1, "destroy: get_fractional_scale:n[wp_fractional_scale_v1]o", "");
pub const wp_fractional_scale_v1 = I("wp_fractional_scale_v1", 1, "destroy:", "preferred_scale:u");
pub const wp_cursor_shape_manager_v1 = I("wp_cursor_shape_manager_v1", 1, "destroy: get_pointer:n[wp_cursor_shape_device_v1]o get_tablet_tool_v2:n[wp_cursor_shape_device_v1]o", "");
pub const wp_cursor_shape_device_v1 = I("wp_cursor_shape_device_v1", 1, "destroy: set_shape:uu", "");
pub const wp_pointer_warp_v1 = I("wp_pointer_warp_v1", 1, "destroy: warp_pointer:ooffu", "");
pub const zwp_text_input_manager_v3 = I("zwp_text_input_manager_v3", 1, "destroy: get_text_input:n[zwp_text_input_v3]o", "");
pub const zwp_text_input_v3 = I("zwp_text_input_v3", 1, "destroy: enable: disable: set_surrounding_text:sii set_text_change_cause:u set_content_type:uu set_cursor_rectangle:iiii commit:", "enter:o leave:o preedit_string:?sii commit_string:?s delete_surrounding_text:uu done:u");
pub const zwp_primary_selection_device_manager_v1 = I("zwp_primary_selection_device_manager_v1", 1, "create_source:n[zwp_primary_selection_source_v1] get_device:n[zwp_primary_selection_device_v1]o destroy:", "");
pub const zwp_primary_selection_device_v1 = I("zwp_primary_selection_device_v1", 1, "set_selection:?ou destroy:", "data_offer:n[zwp_primary_selection_offer_v1] selection:?o");
pub const zwp_primary_selection_source_v1 = I("zwp_primary_selection_source_v1", 1, "offer:s destroy:", "send:sh cancelled:");
pub const zwp_primary_selection_offer_v1 = I("zwp_primary_selection_offer_v1", 1, "receive:sh destroy:", "offer:s");
pub const zxdg_output_manager_v1 = I("zxdg_output_manager_v1", 3, "destroy: get_xdg_output:n[zxdg_output_v1]o", "");
pub const zxdg_output_v1 = I("zxdg_output_v1", 3, "destroy:", "logical_position:ii logical_size:ii done: name:2s description:2s");
pub const zwp_relative_pointer_manager_v1 = I("zwp_relative_pointer_manager_v1", 1, "destroy: get_relative_pointer:n[zwp_relative_pointer_v1]o", "");
pub const zwp_relative_pointer_v1 = I("zwp_relative_pointer_v1", 1, "destroy:", "relative_motion:uuffff");
pub const zwp_pointer_constraints_v1 = I("zwp_pointer_constraints_v1", 1, "destroy: lock_pointer:n[zwp_locked_pointer_v1]oo?ou confine_pointer:n[zwp_confined_pointer_v1]oo?ou", "");
pub const zwp_locked_pointer_v1 = I("zwp_locked_pointer_v1", 1, "destroy: set_cursor_position_hint:ff set_region:?o", "locked: unlocked:");
pub const zwp_confined_pointer_v1 = I("zwp_confined_pointer_v1", 1, "destroy: set_region:?o", "confined: unconfined:");
pub const zwp_pointer_gestures_v1 = I("zwp_pointer_gestures_v1", 3, "get_swipe_gesture:no get_pinch_gesture:n[zwp_pointer_gesture_pinch_v1]o release:2 get_hold_gesture:3no", "");
pub const zwp_pointer_gesture_pinch_v1 = I("zwp_pointer_gesture_pinch_v1", 2, "destroy:", "begin:uuou update:uffff end:uui");
pub const zwp_tablet_manager_v2 = I("zwp_tablet_manager_v2", 1, "get_tablet_seat:n[zwp_tablet_seat_v2]o destroy:", "");
pub const zwp_tablet_seat_v2 = I("zwp_tablet_seat_v2", 1, "destroy:", "tablet_added:n[zwp_tablet_v2] tool_added:n[zwp_tablet_tool_v2] pad_added:n[zwp_tablet_pad_v2]");
pub const zwp_tablet_v2 = I("zwp_tablet_v2", 1, "destroy:", "name:s id:uu path:s done: removed:");
pub const zwp_tablet_tool_v2 = I("zwp_tablet_tool_v2", 1, "set_cursor:u?oii destroy:", "type:u hardware_serial:uu hardware_id_wacom:uu capability:u done: removed: proximity_in:uoo proximity_out: down:u up: motion:ff pressure:u distance:u tilt:ff rotation:f slider:i wheel:fi button:uuu frame:u");
pub const zwp_tablet_pad_v2 = I("zwp_tablet_pad_v2", 1, "set_feedback:usu destroy:", "group:n[zwp_tablet_pad_group_v2] path:s buttons:u done: button:uuu enter:uoo leave:uo removed:");
pub const zwp_tablet_pad_group_v2 = I("zwp_tablet_pad_group_v2", 1, "destroy:", "buttons:a ring:n[zwp_tablet_pad_ring_v2] strip:n[zwp_tablet_pad_strip_v2] modes:u done: mode_switch:uuu");
pub const zwp_tablet_pad_ring_v2 = I("zwp_tablet_pad_ring_v2", 1, "set_feedback:su destroy:", "source:u angle:f stop: frame:u");
pub const zwp_tablet_pad_strip_v2 = I("zwp_tablet_pad_strip_v2", 1, "set_feedback:su destroy:", "source:u position:u stop: frame:u");
pub const xdg_activation_v1 = I("xdg_activation_v1", 1, "destroy: get_activation_token:n[xdg_activation_token_v1] activate:so", "");
pub const xdg_activation_token_v1 = I("xdg_activation_token_v1", 1, "set_serial:uo set_app_id:s set_surface:o commit: destroy:", "done:s");
pub const xdg_toplevel_icon_manager_v1 = I("xdg_toplevel_icon_manager_v1", 1, "destroy: create_icon:n[xdg_toplevel_icon_v1] set_icon:o?o", "icon_size:i done:");
pub const xdg_toplevel_icon_v1 = I("xdg_toplevel_icon_v1", 1, "destroy: set_name:s add_buffer:oi", "");
pub const zxdg_exporter_v2 = I("zxdg_exporter_v2", 1, "destroy: export_toplevel:n[zxdg_exported_v2]o", "");
pub const zxdg_exported_v2 = I("zxdg_exported_v2", 1, "destroy:", "handle:s");
pub const zwp_idle_inhibit_manager_v1 = I("zwp_idle_inhibit_manager_v1", 1, "destroy: create_inhibitor:n[zwp_idle_inhibitor_v1]o", "");
pub const zwp_idle_inhibitor_v1 = I("zwp_idle_inhibitor_v1", 1, "destroy:", "");
pub const ext_background_effect_manager_v1 = I("ext_background_effect_manager_v1", 1, "destroy: get_background_effect:n[ext_background_effect_surface_v1]o", "capabilities:u");
pub const ext_background_effect_surface_v1 = I("ext_background_effect_surface_v1", 1, "destroy: set_blur_region:?o", "");
/// KDE's own, from before there was one for all.
pub const org_kde_kwin_blur_manager = I("org_kde_kwin_blur_manager", 1, "create:n[org_kde_kwin_blur]o unset:o", "");
pub const org_kde_kwin_blur = I("org_kde_kwin_blur", 1, "commit: set_region:?o release:", "");

test "interface tables match the protocol" {
    const t = std.testing;
    const s = wl_surface.interface;
    try t.expectEqual(@as(c_int, 11), s.method_count);
    try t.expectEqualStrings("set_buffer_scale", std.mem.span(s.methods[8].name));
    try t.expectEqualStrings("3i", std.mem.span(s.methods[8].signature));
    try t.expectEqualStrings("n", std.mem.span(s.methods[3].signature));
    try t.expectEqual(@as(u16, 6), @backingInt(wl_surface.Req.commit));
    try t.expectEqual(@as(u16, 9), @backingInt(wl_pointer.Ev.axis_value120));
    const seat = zwp_tablet_seat_v2.interface;
    try t.expectEqual(&zwp_tablet_tool_v2.interface, seat.events[1].types[0].?);
    try t.expectEqual(@as(c_int, 19), zwp_tablet_tool_v2.interface.event_count);
    try t.expectEqualStrings("noo?ou", std.mem.span(zwp_pointer_constraints_v1.interface.methods[1].signature));
    try t.expect(zwp_pointer_constraints_v1.interface.methods[1].types[0].? == &zwp_locked_pointer_v1.interface);
    try t.expect(NewOf(wl_compositor, .create_surface) == wl_surface);
    try t.expect(NewOf(zxdg_exporter_v2, .export_toplevel) == zxdg_exported_v2);
    try t.expectEqualStrings("no", std.mem.span(zxdg_exporter_v2.interface.methods[1].signature));
    try t.expectEqualStrings("s", std.mem.span(zxdg_exported_v2.interface.events[0].signature));
    try t.expect(NewOf(zwp_idle_inhibit_manager_v1, .create_inhibitor) == zwp_idle_inhibitor_v1);
}
