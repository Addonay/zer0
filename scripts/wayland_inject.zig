//! Test input for scripts/verify_os_wayland.sh, built on zer0's own Wayland
//! wire layer: a wlr virtual pointer and a text-input-v3 input method, the
//! two devices a headless compositor lacks.
//!
//!   wayland_inject pointer CMD...   move X Y | click | dclick | right | wheel N | finger DY
//!   wayland_inject ime PREEDIT COMMIT   answer the first activation, then exit
const std = @import("std");
const wl = @import("wl");

pub const zwlr_virtual_pointer_manager_v1 = wl.ProtocolIn(@This(), "zwlr_virtual_pointer_manager_v1", 1, "create_virtual_pointer:?on[zwlr_virtual_pointer_v1] destroy:", "");
pub const zwlr_virtual_pointer_v1 = wl.ProtocolIn(@This(), "zwlr_virtual_pointer_v1", 1, "motion:uff motion_absolute:uuuuu button:uuu axis:uuf frame: axis_source:u axis_stop:uu axis_discrete:uufi destroy:", "");
pub const zwp_input_method_manager_v2 = wl.ProtocolIn(@This(), "zwp_input_method_manager_v2", 1, "get_input_method:on[zwp_input_method_v2] destroy:", "");
pub const zwp_input_method_v2 = wl.ProtocolIn(@This(), "zwp_input_method_v2", 1, "commit_string:s set_preedit_string:sii delete_surrounding_text:uu commit:u get_input_popup_surface:no grab_keyboard:n destroy:", "activate: deactivate: surrounding_text:suu text_change_cause:u content_type:uu done: unavailable:");

const State = struct {
    seat: ?*wl.wl_seat.Object = null,
    pointers: ?*zwlr_virtual_pointer_manager_v1.Object = null,
    ims: ?*zwp_input_method_manager_v2.Object = null,
    active: bool = false,
    done: u32 = 0,
    unavailable: bool = false,

    fn onRegistry(self: *State, reg: *wl.wl_registry.Object, ev: wl.wl_registry.Ev, a: [*]wl.Arg) void {
        if (ev != .global) return;
        const iface = wl.str(a[1]);
        if (std.mem.eql(u8, iface, "wl_seat") and self.seat == null) self.seat = wl.bind(reg, a[0].u, wl.wl_seat, a[2].u);
        if (std.mem.eql(u8, iface, "zwlr_virtual_pointer_manager_v1")) self.pointers = wl.bind(reg, a[0].u, zwlr_virtual_pointer_manager_v1, a[2].u);
        if (std.mem.eql(u8, iface, "zwp_input_method_manager_v2")) self.ims = wl.bind(reg, a[0].u, zwp_input_method_manager_v2, a[2].u);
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
};

fn sleepMs(n: u64) void {
    var ts: std.c.timespec = .{ .sec = @intCast(n / 1000), .nsec = @intCast((n % 1000) * std.time.ns_per_ms) };
    _ = std.c.nanosleep(&ts, null);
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

    if (std.mem.eql(u8, mode, "pointer")) {
        const vp = wl.create(st.pointers orelse return error.NoVirtualPointer, .create_virtual_pointer, .{st.seat}) orelse return error.Failed;
        _ = wl.c.wl_display_roundtrip(d);
        sleepMs(150);
        var t: u32 = 1;
        while (args.next()) |cmd| : (t += 10) {
            if (std.mem.eql(u8, cmd, "move")) {
                const x = try std.fmt.parseInt(u32, args.next() orelse return error.Usage, 10);
                const y = try std.fmt.parseInt(u32, args.next() orelse return error.Usage, 10);
                wl.call(vp, .motion_absolute, .{ t, x, y, 1280, 800 });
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
            } else if (std.mem.eql(u8, cmd, "wheel")) {
                const n = try std.fmt.parseInt(i32, args.next() orelse return error.Usage, 10);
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
        const preedit = args.next() orelse return error.Usage;
        const commit = args.next() orelse return error.Usage;
        var pbuf: [256]u8 = undefined;
        var cbuf: [256]u8 = undefined;
        const im = wl.create(st.ims orelse return error.NoInputMethod, .get_input_method, .{st.seat.?}) orelse return error.Failed;
        wl.listen(im, &st, State.onIme);
        var waited: u32 = 0;
        while (!(st.active and st.done > 0) and !st.unavailable and waited < 100) : (waited += 1) {
            _ = wl.c.wl_display_roundtrip(d);
            sleepMs(50);
        }
        if (!st.active) return error.NeverActivated;
        var serial = st.done;
        wl.call(im, .set_preedit_string, .{ try std.fmt.bufPrintSentinel(&pbuf, "{s}", .{preedit}, 0), 0, @as(i32, @intCast(preedit.len)) });
        wl.call(im, .commit, .{serial});
        _ = wl.c.wl_display_roundtrip(d);
        sleepMs(200);
        serial = st.done;
        wl.call(im, .commit_string, .{try std.fmt.bufPrintSentinel(&cbuf, "{s}", .{commit}, 0)});
        wl.call(im, .commit, .{serial});
        _ = wl.c.wl_display_roundtrip(d);
        sleepMs(200);
        wl.destroy(im, .destroy);
        _ = wl.c.wl_display_roundtrip(d);
    } else return error.Usage;
}
