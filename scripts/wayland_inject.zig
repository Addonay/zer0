//! Test input for scripts/verify_os_wayland.sh, built on zer0's own Wayland
//! wire layer: a wlr virtual pointer, a text-input-v3 input method and a
//! drag source, which a headless compositor otherwise lacks.
//!
//!   wayland_inject pointer CMD...       move X Y | rel DX DY | click | dclick | right | down | up | wheel N | finger DY
//!   wayland_inject ime PREEDIT COMMIT   answer the first activation, then exit
//!   wayland_inject drag URI X Y         open a window, drag URI from it and drop at X Y
//!   wayland_inject stall MS             own the clipboard for MS but never answer reads
const std = @import("std");
const wl = @import("wl");

pub const zwlr_virtual_pointer_manager_v1 = wl.ProtocolIn(@This(), "zwlr_virtual_pointer_manager_v1", 1, "create_virtual_pointer:?on[zwlr_virtual_pointer_v1] destroy:", "");
pub const zwlr_virtual_pointer_v1 = wl.ProtocolIn(@This(), "zwlr_virtual_pointer_v1", 1, "motion:uff motion_absolute:uuuuu button:uuu axis:uuf frame: axis_source:u axis_stop:uu axis_discrete:uufi destroy:", "");
pub const zwp_input_method_manager_v2 = wl.ProtocolIn(@This(), "zwp_input_method_manager_v2", 1, "get_input_method:on[zwp_input_method_v2] destroy:", "");
pub const zwp_input_method_v2 = wl.ProtocolIn(@This(), "zwp_input_method_v2", 1, "commit_string:s set_preedit_string:sii delete_surrounding_text:uu commit:u get_input_popup_surface:no grab_keyboard:n destroy:", "activate: deactivate: surrounding_text:suu text_change_cause:u content_type:uu done: unavailable:");

extern "c" fn memfd_create(name: [*:0]const u8, flags: c_uint) c_int;

const State = struct {
    seat: ?*wl.wl_seat.Object = null,
    pointers: ?*zwlr_virtual_pointer_manager_v1.Object = null,
    ims: ?*zwp_input_method_manager_v2.Object = null,
    compositor: ?*wl.wl_compositor.Object = null,
    wm_base: ?*wl.xdg_wm_base.Object = null,
    shm: ?*wl.wl_shm.Object = null,
    ddm: ?*wl.wl_data_device_manager.Object = null,
    pointer: ?*wl.wl_pointer.Object = null,
    active: bool = false,
    done: u32 = 0,
    unavailable: bool = false,
    configure: ?[2]i32 = null,
    size: [2]i32 = .{ 0, 0 },
    press_serial: u32 = 0,
    uri: [:0]const u8 = "",
    drag_over: bool = false,
    stall: bool = false,

    fn onRegistry(self: *State, reg: *wl.wl_registry.Object, ev: wl.wl_registry.Ev, a: [*]wl.Arg) void {
        if (ev != .global) return;
        const iface = wl.str(a[1]);
        const name = a[0].u;
        const v = a[2].u;
        if (std.mem.eql(u8, iface, "wl_seat") and self.seat == null) {
            self.seat = wl.bind(reg, name, wl.wl_seat, v);
            wl.listen(self.seat.?, self, onSeat);
        }
        if (std.mem.eql(u8, iface, "zwlr_virtual_pointer_manager_v1")) self.pointers = wl.bind(reg, name, zwlr_virtual_pointer_manager_v1, v);
        if (std.mem.eql(u8, iface, "zwp_input_method_manager_v2")) self.ims = wl.bind(reg, name, zwp_input_method_manager_v2, v);
        if (std.mem.eql(u8, iface, "wl_compositor")) self.compositor = wl.bind(reg, name, wl.wl_compositor, v);
        if (std.mem.eql(u8, iface, "xdg_wm_base")) self.wm_base = wl.bind(reg, name, wl.xdg_wm_base, v);
        if (std.mem.eql(u8, iface, "wl_shm")) self.shm = wl.bind(reg, name, wl.wl_shm, v);
        if (std.mem.eql(u8, iface, "wl_data_device_manager")) self.ddm = wl.bind(reg, name, wl.wl_data_device_manager, v);
    }

    fn onSeat(self: *State, seat: *wl.wl_seat.Object, ev: wl.wl_seat.Ev, a: [*]wl.Arg) void {
        if (ev == .capabilities and a[0].u & 1 != 0 and self.pointer == null) {
            self.pointer = wl.create(seat, .get_pointer, .{});
            wl.listen(self.pointer.?, self, onPointer);
        }
    }

    fn onPointer(self: *State, _: *wl.wl_pointer.Object, ev: wl.wl_pointer.Ev, a: [*]wl.Arg) void {
        if (ev == .button and a[3].u == 1) self.press_serial = a[0].u;
    }

    fn onIme(self: *State, _: *zwp_input_method_v2.Object, ev: zwp_input_method_v2.Ev, _: [*]wl.Arg) void {
        switch (ev) {
            .activate => self.active = true,
            .deactivate => self.active = false,
            .done => self.done += 1,
            .unavailable => self.unavailable = true,
            else => {},
        }
    }

    fn onWmBase(_: *State, base: *wl.xdg_wm_base.Object, ev: wl.xdg_wm_base.Ev, a: [*]wl.Arg) void {
        if (ev == .ping) wl.call(base, .pong, .{a[0].u});
    }

    fn onToplevel(self: *State, _: *wl.xdg_toplevel.Object, ev: wl.xdg_toplevel.Ev, a: [*]wl.Arg) void {
        if (ev == .configure) self.size = .{ a[0].i, a[1].i };
    }

    fn onXdgSurface(self: *State, xs: *wl.xdg_surface.Object, _: wl.xdg_surface.Ev, a: [*]wl.Arg) void {
        wl.call(xs, .ack_configure, .{a[0].u});
        self.configure = self.size;
    }

    fn onSource(self: *State, _: *wl.wl_data_source.Object, ev: wl.wl_data_source.Ev, a: [*]wl.Arg) void {
        switch (ev) {
            // A stalling owner keeps the pipe open and silent.
            .send => if (!self.stall) {
                const fd = a[1].h;
                _ = std.c.write(fd, self.uri.ptr, self.uri.len);
                _ = std.c.close(fd);
            },
            .dnd_finished, .cancelled => self.drag_over = true,
            else => {},
        }
    }
};

fn sleepMs(n: u64) void {
    var ts: std.c.timespec = .{ .sec = @intCast(n / 1000), .nsec = @intCast((n % 1000) * std.time.ns_per_ms) };
    _ = std.c.nanosleep(&ts, null);
}

fn int(args: anytype, comptime T: type) !T {
    return std.fmt.parseInt(T, args.next() orelse return error.Usage, 10);
}

pub fn main(init: std.process.Init) !void {
    var args = try init.minimal.args.iterateAllocator(init.gpa);
    defer args.deinit();
    _ = args.next();
    const mode = args.next() orelse return error.Usage;
    if (!wl.load()) return error.NoWayland;
    const d = wl.c.wl_display_connect(null) orelse return error.NoDisplay;
    defer wl.c.wl_display_disconnect(d);
    var st: State = .{};
    const reg = wl.create(d, .get_registry, .{}) orelse return error.NoRegistry;
    wl.listen(reg, &st, State.onRegistry);
    _ = wl.c.wl_display_roundtrip(d);
    _ = wl.c.wl_display_roundtrip(d);

    if (std.mem.eql(u8, mode, "pointer")) {
        const vp = wl.create(st.pointers orelse return error.NoVirtualPointer, .create_virtual_pointer, .{st.seat}) orelse return error.Failed;
        _ = wl.c.wl_display_roundtrip(d);
        sleepMs(150);
        var t: u32 = 1;
        while (args.next()) |cmd| : (t += 10) {
            if (std.mem.eql(u8, cmd, "move")) {
                wl.call(vp, .motion_absolute, .{ t, try int(&args, u32), try int(&args, u32), 1280, 800 });
                wl.call(vp, .frame, .{});
            } else if (std.mem.eql(u8, cmd, "rel")) {
                wl.call(vp, .motion, .{ t, @as(f32, @floatFromInt(try int(&args, i32))), @as(f32, @floatFromInt(try int(&args, i32))) });
                wl.call(vp, .frame, .{});
            } else if (std.mem.eql(u8, cmd, "click") or std.mem.eql(u8, cmd, "dclick") or std.mem.eql(u8, cmd, "right")) {
                const button: u32 = if (cmd[0] == 'r') 0x111 else 0x110;
                const times: usize = if (cmd[0] == 'd') 2 else 1;
                for (0..times) |_| {
                    wl.call(vp, .button, .{ t, button, 1 });
                    wl.call(vp, .frame, .{});
                    wl.call(vp, .button, .{ t + 1, button, 0 });
                    wl.call(vp, .frame, .{});
                    _ = wl.c.wl_display_flush(d);
                    sleepMs(30);
                }
            } else if (std.mem.eql(u8, cmd, "down") or std.mem.eql(u8, cmd, "up")) {
                wl.call(vp, .button, .{ t, 0x110, @intFromBool(cmd[0] == 'd') });
                wl.call(vp, .frame, .{});
            } else if (std.mem.eql(u8, cmd, "wheel")) {
                const n = try int(&args, i32);
                wl.call(vp, .axis_source, .{0});
                wl.call(vp, .axis_discrete, .{ t, 0, @as(f32, @floatFromInt(n * 15)), n });
                wl.call(vp, .frame, .{});
            } else if (std.mem.eql(u8, cmd, "finger")) {
                const dy = try std.fmt.parseFloat(f32, args.next() orelse return error.Usage);
                wl.call(vp, .axis_source, .{1});
                wl.call(vp, .axis, .{ t, 0, dy });
                wl.call(vp, .frame, .{});
                wl.call(vp, .axis_source, .{1});
                wl.call(vp, .axis_stop, .{ t + 5, 0 });
                wl.call(vp, .frame, .{});
            } else return error.Usage;
            _ = wl.c.wl_display_roundtrip(d);
            sleepMs(120);
        }
        sleepMs(200);
        wl.destroy(vp, .destroy);
        _ = wl.c.wl_display_roundtrip(d);
    } else if (std.mem.eql(u8, mode, "ime")) {
        var pbuf: [256]u8 = undefined;
        var cbuf: [256]u8 = undefined;
        const preedit = try std.fmt.bufPrintSentinel(&pbuf, "{s}", .{args.next() orelse return error.Usage}, 0);
        const commit = try std.fmt.bufPrintSentinel(&cbuf, "{s}", .{args.next() orelse return error.Usage}, 0);
        const im = wl.create(st.ims orelse return error.NoInputMethod, .get_input_method, .{st.seat.?}) orelse return error.Failed;
        wl.listen(im, &st, State.onIme);
        var waited: u32 = 0;
        while (!(st.active and st.done > 0) and !st.unavailable and waited < 100) : (waited += 1) {
            _ = wl.c.wl_display_roundtrip(d);
            sleepMs(50);
        }
        if (!st.active) return error.NeverActivated;
        wl.call(im, .set_preedit_string, .{ preedit, 0, @as(i32, @intCast(preedit.len)) });
        wl.call(im, .commit, .{st.done});
        _ = wl.c.wl_display_roundtrip(d);
        sleepMs(200);
        wl.call(im, .commit_string, .{commit});
        wl.call(im, .commit, .{st.done});
        _ = wl.c.wl_display_roundtrip(d);
        sleepMs(200);
        wl.destroy(im, .destroy);
        _ = wl.c.wl_display_roundtrip(d);
    } else if (std.mem.eql(u8, mode, "drag") or std.mem.eql(u8, mode, "stall")) {
        st.stall = mode[0] == 's';
        var ubuf: [1024]u8 = undefined;
        var drop_x: u32 = 0;
        var drop_y: u32 = 0;
        var hold_ms: u64 = 0;
        if (st.stall) {
            hold_ms = try int(&args, u64);
        } else {
            st.uri = try std.fmt.bufPrintSentinel(&ubuf, "{s}\r\n", .{args.next() orelse return error.Usage}, 0);
            drop_x = try int(&args, u32);
            drop_y = try int(&args, u32);
        }
        wl.listen(st.wm_base orelse return error.NoShell, &st, State.onWmBase);
        const surface = wl.create(st.compositor.?, .create_surface, .{}).?;
        const xs = wl.create(st.wm_base.?, .get_xdg_surface, .{surface}).?;
        const top = wl.create(xs, .get_toplevel, .{}).?;
        wl.listen(xs, &st, State.onXdgSurface);
        wl.listen(top, &st, State.onToplevel);
        wl.call(top, .set_title, .{"drag source"});
        wl.call(surface, .commit, .{});
        // Commit a buffer for each configure so the tiling layout settles.
        var mapped: [2]i32 = .{ 0, 0 };
        for (0..6) |_| {
            _ = wl.c.wl_display_roundtrip(d);
            const cfg = st.configure orelse continue;
            const w: i32 = if (cfg[0] > 0) cfg[0] else 300;
            const h: i32 = if (cfg[1] > 0) cfg[1] else 300;
            if (w != mapped[0] or h != mapped[1]) {
                mapped = .{ w, h };
                const size: usize = @intCast(w * h * 4);
                const fd = memfd_create("drag", 1);
                _ = std.c.ftruncate(fd, @intCast(size));
                const pool = wl.create(st.shm.?, .create_pool, .{ fd, size }).?;
                const buffer = wl.create(pool, .create_buffer, .{ 0, w, h, w * 4, 0 }).?;
                wl.destroy(pool, .destroy);
                _ = std.c.close(fd);
                wl.call(surface, .attach, .{ buffer, 0, 0 });
                wl.call(surface, .damage, .{ 0, 0, w, h });
                wl.call(surface, .commit, .{});
            }
            sleepMs(80);
        }
        const device = wl.create(st.ddm.?, .get_data_device, .{st.seat.?}).?;
        const vp = wl.create(st.pointers orelse return error.NoVirtualPointer, .create_virtual_pointer, .{st.seat}).?;
        _ = wl.c.wl_display_roundtrip(d);
        // The compositor sets a new pointer device up asynchronously.
        sleepMs(150);
        _ = wl.c.wl_display_roundtrip(d);
        // New windows tile right of the probe; press inside this one.
        wl.call(vp, .motion_absolute, .{ 1, 960, 400, 1280, 800 });
        wl.call(vp, .frame, .{});
        _ = wl.c.wl_display_roundtrip(d);
        sleepMs(100);
        wl.call(vp, .button, .{ 2, 0x110, 1 });
        wl.call(vp, .frame, .{});
        var waited: u32 = 0;
        while (st.press_serial == 0 and waited < 40) : (waited += 1) {
            _ = wl.c.wl_display_roundtrip(d);
            sleepMs(25);
        }
        if (st.press_serial == 0) return error.NoPress;
        const source = wl.create(st.ddm.?, .create_data_source, .{}).?;
        wl.listen(source, &st, State.onSource);
        if (st.stall) {
            wl.call(vp, .button, .{ 3, 0x110, 0 });
            wl.call(vp, .frame, .{});
            wl.call(source, .offer, .{"text/plain;charset=utf-8"});
            wl.call(device, .set_selection, .{ source, st.press_serial });
            var held: u64 = 0;
            while (held < hold_ms) : (held += 50) {
                _ = wl.c.wl_display_roundtrip(d);
                sleepMs(50);
            }
            return;
        }
        wl.call(source, .offer, .{"text/uri-list"});
        wl.call(source, .set_actions, .{1});
        wl.call(device, .start_drag, .{ source, surface, null, st.press_serial });
        _ = wl.c.wl_display_roundtrip(d);
        var x: u32 = 960;
        while (x > drop_x) {
            x = @max(drop_x, x -| 100);
            wl.call(vp, .motion_absolute, .{ 10 + x, x, drop_y, 1280, 800 });
            wl.call(vp, .frame, .{});
            _ = wl.c.wl_display_roundtrip(d);
            sleepMs(40);
        }
        wl.call(vp, .button, .{ 3000, 0x110, 0 });
        wl.call(vp, .frame, .{});
        waited = 0;
        while (!st.drag_over and waited < 60) : (waited += 1) {
            _ = wl.c.wl_display_roundtrip(d);
            sleepMs(50);
        }
        if (!st.drag_over) return error.DropNotFinished;
    } else return error.Usage;
}
