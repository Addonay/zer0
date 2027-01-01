//! Wayland backend for `zer0.os` (contract: ../BACKENDS.md).
//!
//! Speaks the protocol straight through libwayland-client (see wl_proto.zig)
//! with no generated C, libdecor or helper threads: xdg-shell windows with
//! server-side decorations when offered and zer0's own frame otherwise
//! (wl_frame.zig), fractional scaling through a
//! viewport, xkbcommon keyboards with client-side repeat folded into the poll
//! timeout, text-input-v3, clipboard and primary selection served and read
//! through non-blocking pipes, drag and drop, cursor-shape-v1 with an
//! Xcursor fallback, pointer constraints, gestures, tablets and outputs.
const std = @import("std");
const os = @import("../root.zig");
const types = @import("../types.zig");
const Payload = @import("../payload.zig").Payload;
const sys = @import("sys.zig");
const keymap = @import("keymap.zig");
const wl = @import("wl_proto.zig");
const xcursor = @import("wl_cursor.zig");
const uris = @import("uri_list.zig");
const RoundRows = @import("../round_region.zig").Rows;
const wf = @import("wl_frame.zig");

const Event = types.Event;
const Modifiers = types.Modifiers;
const Arg = wl.Arg;
const ms = std.time.ns_per_ms;

const clipboard_timeout_ns = 2 * std.time.ns_per_s;
const write_timeout_ns = 5 * std.time.ns_per_s;
/// How long a new window waits for the compositor to say its scale before
/// its first size is reported at a guessed one.
const scale_wait_ns = 60 * std.time.ns_per_ms;
/// How long a new window waits for its first configure.
const configure_wait_ns = 2 * std.time.ns_per_s;
const clipboard_limit = 256 << 20;
/// xdg_toplevel tiled_left..tiled_bottom.
const tiled_states: u32 = 0b1_1110_0000;

extern "c" fn memfd_create(name: [*:0]const u8, flags: c_uint) c_int;
extern "c" fn unsetenv(name: [*:0]const u8) c_int;
extern "c" fn pthread_sigmask(how: c_int, set: *const SigSet, old: ?*SigSet) c_int;
extern "c" fn sigtimedwait(set: *const SigSet, info: ?*anyopaque, timeout: *const [2]isize) c_int;

/// glibc and musl use a 1024-bit signal set.
const SigSet = [1024 / @bitSizeOf(c_ulong)]c_ulong;

/// Globals bound once from the registry. The field type names the protocol.
const Globals = struct {
    compositor: ?*wl.wl_compositor.Object = null,
    subcompositor: ?*wf.wl_subcompositor.Object = null,
    shm: ?*wl.wl_shm.Object = null,
    wm_base: ?*wl.xdg_wm_base.Object = null,
    data_devices: ?*wl.wl_data_device_manager.Object = null,
    primary: ?*wl.zwp_primary_selection_device_manager_v1.Object = null,
    decorations: ?*wl.zxdg_decoration_manager_v1.Object = null,
    viewporter: ?*wl.wp_viewporter.Object = null,
    fractional: ?*wl.wp_fractional_scale_manager_v1.Object = null,
    cursor_shape: ?*wl.wp_cursor_shape_manager_v1.Object = null,
    warp: ?*wl.wp_pointer_warp_v1.Object = null,
    text_input: ?*wl.zwp_text_input_manager_v3.Object = null,
    xdg_output: ?*wl.zxdg_output_manager_v1.Object = null,
    relative: ?*wl.zwp_relative_pointer_manager_v1.Object = null,
    constraints: ?*wl.zwp_pointer_constraints_v1.Object = null,
    gestures: ?*wl.zwp_pointer_gestures_v1.Object = null,
    tablet: ?*wl.zwp_tablet_manager_v2.Object = null,
    activation: ?*wl.xdg_activation_v1.Object = null,
    icons: ?*wl.xdg_toplevel_icon_manager_v1.Object = null,
    exporter: ?*wl.zxdg_exporter_v2.Object = null,
    idle_inhibit: ?*wl.zwp_idle_inhibit_manager_v1.Object = null,
    background_effect: ?*wl.ext_background_effect_manager_v1.Object = null,
    kde_blur: ?*wl.org_kde_kwin_blur_manager.Object = null,
};

/// Free an object with its destructor request when the protocol has one.
fn drop(obj: anytype) void {
    const P = wl.ProtocolOf(@TypeOf(obj));
    if (comptime @hasField(P.Req, "destroy")) wl.destroy(obj, .destroy) else wl.release(obj);
}

/// Free an input device or output, using `release` where the bound version has it.
fn dropDevice(obj: anytype, since: u32) void {
    if (wl.version(obj) >= since) wl.destroy(obj, .release) else wl.release(obj);
}

fn dropOpt(ptr: anytype) void {
    if (ptr.*) |o| drop(o);
    ptr.* = null;
}

/// Copy `s` into `buf` as a C string, cut at a UTF-8 boundary so it fits.
fn cstr(buf: []u8, s: []const u8) [:0]const u8 {
    var n = @min(s.len, buf.len - 1);
    while (n > 0 and n < s.len and s[n] & 0xc0 == 0x80) n -= 1;
    @memcpy(buf[0..n], s[0..n]);
    buf[n] = 0;
    return buf[0..n :0];
}

/// Width, height and corner radius of the area that is blurred.
const BlurShape = [3]i32;

const SurroundingWindow = struct { start: usize = 0, end: usize = 0 };

/// text-input-v3 carries at most 4000 bytes of surrounding text. Take a
/// window of whole characters around the caret and selection, at most `max`
/// bytes; the caret and anchor are sent relative to its start. The input
/// method's delete requests count bytes from the selection, so they need no
/// mapping back. Null when the selection alone does not fit.
fn surroundingWindow(text: []const u8, cursor: u32, anchor: u32, max: usize) ?SurroundingWindow {
    const lo: usize = @min(@min(cursor, anchor), text.len);
    const hi: usize = @min(@max(cursor, anchor), text.len);
    if (hi - lo > max) return null;
    if (text.len <= max) return .{ .start = 0, .end = text.len };
    const spare = (max - (hi - lo)) / 2;
    var start = lo - @min(spare, lo);
    // Room not used after the selection goes before it, and the other way.
    const after_room = text.len - hi;
    if (after_room < spare) start -|= spare - after_room;
    while (start < lo and text[start] & 0xc0 == 0x80) start += 1;
    var end = @min(text.len, start + max);
    while (end > hi and end < text.len and text[end] & 0xc0 == 0x80) end -= 1;
    return .{ .start = start, .end = end };
}

test "surrounding text over the protocol limit is a window around the caret" {
    var big: [10_000]u8 = undefined;
    for (&big, 0..) |*b, i| b.* = if (i % 3 == 0) 0xc3 else if (i % 3 == 1) 0xa9 else 'x';
    const w = surroundingWindow(&big, 6000, 6000, 3999).?;
    try std.testing.expect(w.end - w.start <= 3999);
    try std.testing.expect(w.start <= 6000 and w.end >= 6000);
    try std.testing.expect(big[w.start] & 0xc0 != 0x80);
    try std.testing.expect(w.end == big.len or big[w.end] & 0xc0 != 0x80);
    // Near the end the window shifts back to use all its room.
    const tail = surroundingWindow(&big, 9999, 9999, 3999).?;
    try std.testing.expect(tail.end == big.len and tail.end - tail.start >= 3990);
    // Small text goes whole; an oversized selection goes not at all.
    try std.testing.expectEqual(SurroundingWindow{ .start = 0, .end = 5 }, surroundingWindow("hello", 2, 2, 3999).?);
    try std.testing.expect(surroundingWindow(&big, 0, 5000, 3999) == null);
}

/// A string allocated with `dupeSentinel` and kept as a plain slice.
fn z(s: []const u8) [:0]const u8 {
    return s.ptr[0..s.len :0];
}

fn freeZ(a: std.mem.Allocator, s: []const u8) void {
    a.free(z(s));
}

fn displayId(name: u32) types.DisplayId {
    return @fromBackingInt(name);
}

fn int(v: f32) i32 {
    return @intFromFloat(@round(v));
}

pub const Platform = struct {
    core: *os.Platform,
    display: *wl.wl_display.Object,
    registry: ?*wl.wl_registry.Object = null,
    g: Globals = .{},
    seats: std.ArrayList(*Seat) = .empty,
    outputs: std.ArrayList(*Output) = .empty,
    windows: std.ArrayList(*Window) = .empty,
    display_list: std.ArrayList(types.Display) = .empty,
    xkb_ctx: *wl.XkbContext,
    compose_table: ?*wl.XkbComposeTable = null,
    selections: [2]Selection = .{ .{}, .{} },
    /// The drag we are the source of.
    drag: ?DragSource = null,
    reads: std.ArrayList(Read) = .empty,
    writes: std.ArrayList(Write) = .empty,
    cursors: std.ArrayList(CachedCursor) = .empty,
    polls: std.ArrayList(sys.pollfd) = .empty,
    /// Newest input serial and its seat, for selections, moves and menus.
    serial: u32 = 0,
    serial_seat: ?*Seat = null,
    /// The connection failed; every window was told to close.
    dead: bool = false,
    /// The compositor blurs, by `ext_background_effect_manager_v1`.
    can_blur: bool = false,
    /// Startup roundtrips are over; outputs found later count as added.
    ready: bool = false,
    /// The theme frames were last drawn in.
    theme: types.Theme = .unknown,

    fn gpa(self: *const Platform) std.mem.Allocator {
        return self.core.allocator;
    }

    pub fn init(core: *os.Platform) !*Platform {
        if (!wl.load()) return error.NoDisplay;
        const display = wl.c.wl_display_connect(null) orelse return error.NoDisplay;
        const ctx = wl.xkb.xkb_context_new(0) orelse {
            wl.c.wl_display_disconnect(display);
            return error.BackendFailed;
        };
        const self = core.allocator.create(Platform) catch |err| {
            wl.xkb.xkb_context_unref(ctx);
            wl.c.wl_display_disconnect(display);
            return err;
        };
        self.* = .{ .core = core, .display = display, .xkb_ctx = ctx };
        errdefer self.deinit();
        const reg = wl.create(display, .get_registry, .{}) orelse return error.BackendFailed;
        self.registry = reg;
        wl.listen(reg, self, onRegistry);
        if (wl.c.wl_display_roundtrip(display) < 0) return error.BackendFailed;
        const wm_base = self.g.wm_base orelse return error.NoDisplay;
        if (self.g.compositor == null) return error.NoDisplay;
        wl.listen(wm_base, self, onWmBase);
        if (self.g.background_effect) |m| wl.listen(m, self, onBackgroundEffect);
        for (self.seats.items) |s| s.attach();
        for (self.outputs.items) |o| o.attach();
        if (wl.c.wl_display_roundtrip(display) < 0) return error.BackendFailed;
        self.loadCompose();
        self.ready = true;
        return self;
    }

    fn loadCompose(self: *Platform) void {
        const new = wl.xkb.xkb_compose_table_new_from_locale orelse return;
        const locale = sys.env("LC_ALL") orelse sys.env("LC_CTYPE") orelse sys.env("LANG") orelse "C";
        var buf: [128]u8 = undefined;
        self.compose_table = new(self.xkb_ctx, cstr(&buf, if (locale.len == 0) "C" else locale), 0);
    }

    pub fn deinit(self: *Platform) void {
        const a = self.gpa();
        for (self.reads.items) |*r| r.deinit(self);
        self.reads.deinit(a);
        for (self.writes.items) |*w| w.deinit(a);
        self.writes.deinit(a);
        self.endDrag(.none);
        for (&self.selections) |*s| s.clear();
        for (self.cursors.items) |cc| wl.destroy(cc.buffer, .destroy);
        self.cursors.deinit(a);
        while (self.seats.pop()) |s| s.destroy();
        self.seats.deinit(a);
        while (self.outputs.pop()) |o| o.destroy();
        self.outputs.deinit(a);
        self.windows.deinit(a);
        self.display_list.deinit(a);
        self.polls.deinit(a);
        inline for (@typeInfo(Globals).@"struct".field_names) |name| dropOpt(&@field(self.g, name));
        if (self.registry) |r| wl.release(r);
        if (self.compose_table) |t| wl.xkb.xkb_compose_table_unref.?(t);
        wl.xkb.xkb_context_unref(self.xkb_ctx);
        _ = wl.c.wl_display_flush(self.display);
        wl.c.wl_display_disconnect(self.display);
        a.destroy(self);
    }

    fn onRegistry(self: *Platform, reg: *wl.wl_registry.Object, ev: wl.wl_registry.Ev, a: [*]Arg) void {
        switch (ev) {
            .global => {
                const name = a[0].u;
                const iface = wl.str(a[1]);
                const ver = a[2].u;
                const info = @typeInfo(Globals).@"struct";
                inline for (info.field_names, info.field_types) |field, T| {
                    const P = wl.ProtocolOf(T);
                    if (std.mem.eql(u8, iface, std.mem.span(P.interface.name))) {
                        if (@field(self.g, field) == null) @field(self.g, field) = wl.bind(reg, name, P, ver);
                        return;
                    }
                }
                if (std.mem.eql(u8, iface, "wl_seat")) {
                    Seat.create(self, name, wl.bind(reg, name, wl.wl_seat, ver) orelse return);
                } else if (std.mem.eql(u8, iface, "wl_output")) {
                    Output.create(self, name, wl.bind(reg, name, wl.wl_output, ver) orelse return);
                }
            },
            .global_remove => {
                const name = a[0].u;
                for (self.seats.items, 0..) |s, i| if (s.name == name) {
                    _ = self.seats.orderedRemove(i);
                    s.destroy();
                    return;
                };
                for (self.outputs.items, 0..) |o, i| if (o.name == name) {
                    _ = self.outputs.orderedRemove(i);
                    for (self.windows.items) |w| w.outputLeft(name);
                    if (o.announced) self.core.push(.{ .data = .{ .display_removed = displayId(name) } });
                    o.destroy();
                    return;
                };
            },
        }
    }

    fn onWmBase(_: *Platform, base: *wl.xdg_wm_base.Object, ev: wl.xdg_wm_base.Ev, a: [*]Arg) void {
        if (ev == .ping) wl.call(base, .pong, .{a[0].u});
    }

    /// Which effects the compositor has; it may switch them on and off.
    fn onBackgroundEffect(
        self: *Platform,
        _: *wl.ext_background_effect_manager_v1.Object,
        _: wl.ext_background_effect_manager_v1.Ev,
        a: [*]Arg,
    ) void {
        const blur = 1;
        self.can_blur = a[0].u & blur != 0;
    }

    fn windowFor(self: *const Platform, surface: ?*wl.Proxy) ?*Window {
        const s = surface orelse return null;
        for (self.windows.items) |w| if (wl.proxy(w.surface) == s) return w;
        return null;
    }

    /// The window and frame part a surface belongs to, for frame subsurfaces.
    fn frameFor(self: *const Platform, surface: ?*wl.Proxy) ?FramePart {
        const s = surface orelse return null;
        for (self.windows.items) |w| if (w.frame) |f| if (f.partOf(s)) |part| return .{ .w = w, .part = part };
        return null;
    }

    fn outputFor(self: *const Platform, out: ?*wl.Proxy) ?*Output {
        const o = out orelse return null;
        for (self.outputs.items) |item| if (wl.proxy(item.output) == o) return item;
        return null;
    }

    fn output(self: *const Platform, name: u32) ?*Output {
        for (self.outputs.items) |o| if (o.name == name) return o;
        return null;
    }

    /// The seat input came from last, else the first seat.
    fn activeSeat(self: *const Platform) ?*Seat {
        if (self.serial_seat) |s| return s;
        return if (self.seats.items.len > 0) self.seats.items[0] else null;
    }

    fn noteSerial(self: *Platform, seat: *Seat, serial: u32) void {
        self.serial = serial;
        self.serial_seat = seat;
        for (&self.selections, 0..) |*s, i| if (s.pending_bind) self.bindSelection(@fromBackingInt(@intCast(i)));
    }

    fn markDead(self: *Platform) void {
        if (self.dead) return;
        self.dead = true;
        self.core.push(.{ .data = .desktop_gone });
    }

    // ---- pump ------------------------------------------------------------

    pub fn pump(self: *Platform, timeout_ns: ?u64, extra: []sys.pollfd) void {
        if (self.dead) {
            _ = sys.pollFds(extra, timeout_ns);
            return;
        }
        // root.zig reads theme changes after the backend pumps; redraw frames on the next pass.
        const theme = self.core.theme();
        if (theme != self.theme) {
            self.theme = theme;
            for (self.windows.items) |w| w.syncFrame(true);
        }
        const d = self.display;
        while (wl.c.wl_display_prepare_read(d) != 0) {
            if (wl.c.wl_display_dispatch_pending(d) < 0) return self.markDead();
        }
        const flushed = wl.c.wl_display_flush(d) >= 0;
        const start = sys.nowNs();
        var deadline: ?u64 = if (!self.core.events.isEmpty()) start else if (timeout_ns) |t| start +| t else null;
        for (self.seats.items) |s| if (s.repeat_key != 0) {
            deadline = @min(deadline orelse s.repeat_at, s.repeat_at);
        };
        for (self.reads.items) |r| deadline = @min(deadline orelse r.deadline, r.deadline);
        for (self.writes.items) |w| deadline = @min(deadline orelse w.deadline, w.deadline);

        const a = self.gpa();
        const n_reads = self.reads.items.len;
        const n_writes = self.writes.items.len;
        self.polls.clearRetainingCapacity();
        self.polls.ensureTotalCapacity(a, 1 + n_reads + n_writes + extra.len) catch {
            wl.c.wl_display_cancel_read(d);
            _ = sys.pollFds(extra, 0);
            return;
        };
        self.polls.appendAssumeCapacity(.{ .fd = wl.c.wl_display_get_fd(d), .events = sys.POLL.IN | @as(i16, if (flushed) 0 else sys.POLL.OUT), .revents = 0 });
        for (self.reads.items) |r| self.polls.appendAssumeCapacity(.{ .fd = r.fd, .events = sys.POLL.IN, .revents = 0 });
        for (self.writes.items) |w| self.polls.appendAssumeCapacity(.{ .fd = w.fd, .events = sys.POLL.OUT, .revents = 0 });
        for (extra) |*p| {
            p.revents = 0;
            self.polls.appendAssumeCapacity(p.*);
        }
        _ = sys.pollFds(self.polls.items, if (deadline) |dl| dl -| start else null);
        const polls = self.polls.items;
        for (extra, polls[1 + n_reads + n_writes ..]) |*dst, src| dst.revents = src.revents;

        if (polls[0].revents & (sys.POLL.IN | sys.POLL.HUP | sys.POLL.ERR) != 0) {
            if (wl.c.wl_display_read_events(d) < 0) return self.markDead();
        } else wl.c.wl_display_cancel_read(d);
        if (wl.c.wl_display_dispatch_pending(d) < 0) return self.markDead();

        // Reads and writes added while dispatching sit past the polled ones.
        const now = sys.nowNs();
        var i = n_reads;
        while (i > 0) {
            i -= 1;
            if (self.reads.items[i].service(self, sys.readable(polls[1 + i]), now)) {
                var r = self.reads.orderedRemove(i);
                r.deinit(self);
            }
        }
        i = n_writes;
        while (i > 0) {
            i -= 1;
            if (self.writes.items[i].service(polls[1 + n_reads + i].revents != 0, now)) {
                var w = self.writes.orderedRemove(i);
                w.deinit(a);
            }
        }
        for (self.seats.items) |s| s.repeatDue(now);
        _ = wl.c.wl_display_flush(d);
    }

    // ---- displays --------------------------------------------------------

    pub fn displays(self: *Platform) []const types.Display {
        self.display_list.clearRetainingCapacity();
        for (self.outputs.items) |o| {
            if (!o.announced) continue;
            var info = o.info;
            info.primary = self.display_list.items.len == 0;
            self.display_list.append(self.gpa(), info) catch break;
        }
        return self.display_list.items;
    }

    // ---- clipboard -------------------------------------------------------

    /// Takes `data` over.
    pub fn setClipboard(self: *Platform, target: types.ClipboardTarget, data: *Payload) !void {
        var fresh: Selection = .{};
        if (data.mimes.items.len > 0) {
            fresh.payload = data.*;
            switch (target) {
                .clipboard => if (self.g.data_devices) |m| if (wl.create(m, .create_data_source, .{})) |src| {
                    fresh.source = .{ .data = src };
                    self.offerAll(src, data);
                },
                .primary => if (self.g.primary) |m| if (wl.create(m, .create_source, .{})) |src| {
                    fresh.source = .{ .primary = src };
                    self.offerAll(src, data);
                },
            }
        } else data.deinit();
        // Hand over before freeing the old source so the selection never lapses.
        const sel = &self.selections[@backingInt(target)];
        var old = sel.*;
        sel.* = fresh;
        self.bindSelection(target);
        old.clear();
    }

    fn offerAll(self: *Platform, src: anytype, data: *const Payload) void {
        wl.listen(src, self, onSource);
        for (data.mimes.items) |mime| wl.call(src, .offer, .{z(mime)});
    }

    fn bindSelection(self: *Platform, target: types.ClipboardTarget) void {
        const sel = &self.selections[@backingInt(target)];
        if (self.serial == 0) {
            sel.pending_bind = true;
            return;
        }
        sel.pending_bind = false;
        const seat = self.activeSeat() orelse return;
        switch (target) {
            .clipboard => if (seat.data_device) |dev| wl.call(dev, .set_selection, .{ if (sel.source) |s| s.data else null, self.serial }),
            .primary => if (seat.primary_device) |dev| wl.call(dev, .set_selection, .{ if (sel.source) |s| s.primary else null, self.serial }),
        }
    }

    fn onSource(self: *Platform, src: anytype, ev: anytype, a: [*]Arg) void {
        if (@TypeOf(src) == *wl.wl_data_source.Object) if (self.drag) |*d| if (d.source == src) return self.onDragSource(d, ev, a);
        const target: types.ClipboardTarget = if (@TypeOf(src) == *wl.wl_data_source.Object) .clipboard else .primary;
        const sel = &self.selections[@backingInt(target)];
        const current = sel.source != null and wl.proxy(src) == sel.source.?.proxy();
        if (ev == .send) {
            const fd = a[1].h;
            if (!current) return sys.closeFd(fd);
            self.serve(fd, sel.payload.?.get(wl.str(a[0])) orelse return sys.closeFd(fd));
        } else if (ev == .cancelled and current) {
            sel.clear();
            sel.cancel_reported = true;
            self.core.push(.{ .data = .{ .clipboard_changed = target } });
        }
    }

    fn onDragSource(self: *Platform, d: *DragSource, ev: wl.wl_data_source.Ev, a: [*]Arg) void {
        switch (ev) {
            .send => self.serve(a[1].h, d.payload.get(wl.str(a[0])) orelse return sys.closeFd(a[1].h)),
            .action => d.action = switch (a[0].u) {
                1 => .copy,
                2 => .move,
                else => .none,
            },
            .cancelled => self.endDrag(.none),
            .dnd_finished => self.endDrag(d.action),
            .target, .dnd_drop_performed => {},
        }
    }

    fn endDrag(self: *Platform, action: types.DragAction) void {
        var d = self.drag orelse return;
        self.drag = null;
        d.payload.deinit();
        wl.destroy(d.source, .destroy);
        if (d.icon) |s| wl.destroy(s, .destroy);
        if (d.icon_buffer) |b| wl.destroy(b, .destroy);
        self.core.push(.{ .window = d.window, .data = .{ .drag_finished = action } });
    }

    /// Write a selection to a receiving client without ever blocking: what
    /// the pipe takes now is written at once, the rest finishes in later
    /// pumps. Large payloads stream; a reader that stalls for 5 s is dropped.
    fn serve(self: *Platform, fd: sys.fd_t, bytes: []const u8) void {
        sys.setNonBlocking(fd);
        const n = writeNoSigpipe(fd, bytes);
        if (n < 0 or n == bytes.len) return sys.closeFd(fd);
        const rest = self.gpa().dupe(u8, bytes[@intCast(n)..]) catch return sys.closeFd(fd);
        self.writes.append(self.gpa(), .{ .fd = fd, .bytes = rest, .deadline = sys.nowNs() + write_timeout_ns }) catch {
            self.gpa().free(rest);
            sys.closeFd(fd);
        };
    }

    pub fn readClipboard(self: *Platform, target: types.ClipboardTarget, mime: []const u8, request: u32) void {
        if (self.readFromOffer(target, mime, request)) return;
        const sel = &self.selections[@backingInt(target)];
        const ev = &self.core.events;
        const bytes = if (sel.payload) |*held| held.get(mime) else null;
        self.core.push(.{ .data = .{ .clipboard_data = .{
            .request = request,
            .target = target,
            .mime = ev.dupe(mime) orelse "",
            .bytes = if (bytes) |b| ev.dupe(b) else null,
        } } });
    }

    /// Start reading another client's selection; false when it must be
    /// answered at once (our own selection, nothing offered, no such type).
    fn readFromOffer(self: *Platform, target: types.ClipboardTarget, mime: []const u8, request: u32) bool {
        if (self.selections[@backingInt(target)].payload != null) return false;
        const seat = self.activeSeat() orelse return false;
        const offer = seat.selection[@backingInt(target)] orelse return false;
        const have = offer.match(mime) orelse return false;
        const owned_mime = self.gpa().dupe(u8, mime) catch return false;
        if (self.startRead(offer, have, .{ .clip = .{ .request = request, .target = target, .mime = owned_mime } })) return true;
        self.gpa().free(owned_mime);
        return false;
    }

    fn startRead(self: *Platform, offer: *Offer, mime: [:0]const u8, kind: Read.Kind) bool {
        const fds = sys.makePipe(true) catch return false;
        switch (offer.obj) {
            inline else => |o| wl.call(o, .receive, .{ mime, fds[1] }),
        }
        // libwayland duplicated the descriptor while marshalling.
        sys.closeFd(fds[1]);
        self.reads.append(self.gpa(), .{ .fd = fds[0], .deadline = sys.nowNs() + clipboard_timeout_ns, .kind = kind }) catch {
            sys.closeFd(fds[0]);
            return false;
        };
        _ = wl.c.wl_display_flush(self.display);
        return true;
    }

    pub fn clipboardMimes(self: *Platform, target: types.ClipboardTarget) []const []const u8 {
        const sel = &self.selections[@backingInt(target)];
        if (sel.payload) |*held| return held.mimes.items;
        const seat = self.activeSeat() orelse return &.{};
        const offer = seat.selection[@backingInt(target)] orelse return &.{};
        return offer.mimes.items;
    }

    // ---- cursors ---------------------------------------------------------

    /// An immutable shared-memory buffer of premultiplied ARGB pixels.
    fn pixelBuffer(self: *Platform, pixels: []const u32, w: u32, h: u32) ?*wl.wl_buffer.Object {
        const shm = self.g.shm orelse return null;
        const fd = memfd_create("zer0-pixels", 1);
        if (fd < 0) return null;
        defer sys.closeFd(fd);
        const bytes = std.mem.sliceAsBytes(pixels);
        if (writeNoSigpipe(fd, bytes) != bytes.len) return null;
        const pool = wl.create(shm, .create_pool, .{ fd, bytes.len }) orelse return null;
        defer wl.destroy(pool, .destroy);
        return wl.create(pool, .create_buffer, .{ 0, w, h, w * 4, 0 });
    }

    fn cursorBuffer(self: *Platform, cursor: types.Cursor, scale: u32) ?CachedCursor {
        for (self.cursors.items) |cc| if (cc.cursor == cursor and cc.scale == scale) return cc;
        if (self.g.shm == null) return null;
        const a = self.gpa();
        const size = xcursor.userSize() * scale;
        const img = xcursor.load(a, &.{ cursor.themeName(), cursor.legacyName() orelse "default" }, size) orelse
            xcursor.load(a, &.{ "default", "left_ptr" }, size) orelse return null;
        defer img.deinit(a);
        // Buffer sizes must divide by the buffer scale; pad with transparency.
        const w = std.mem.alignForward(u32, img.width, scale);
        const h = std.mem.alignForward(u32, img.height, scale);
        const pixels = a.alloc(u32, w * h) catch return null;
        defer a.free(pixels);
        @memset(pixels, 0);
        for (0..img.height) |y| @memcpy(pixels[y * w ..][0..img.width], img.pixels[y * img.width ..][0..img.width]);
        const buffer = self.pixelBuffer(pixels, w, h) orelse return null;
        const cc: CachedCursor = .{ .cursor = cursor, .scale = scale, .buffer = buffer, .hot_x = img.hot_x / scale, .hot_y = img.hot_y / scale };
        self.cursors.append(a, cc) catch {
            wl.destroy(buffer, .destroy);
            return null;
        };
        return cc;
    }
};

const FramePart = struct { w: *Window, part: wf.Part };

const CachedCursor = struct {
    cursor: types.Cursor,
    scale: u32,
    buffer: *wl.wl_buffer.Object,
    hot_x: u32,
    hot_y: u32,
};

/// Write what the descriptor takes without letting a closed reader kill the
/// process with SIGPIPE: block the signal for this thread, write, consume a
/// raised SIGPIPE. Returns bytes written, or -1 when the reader is gone.
fn writeNoSigpipe(fd: sys.fd_t, bytes: []const u8) isize {
    var set: SigSet = @splat(0);
    set[0] = 1 << (13 - 1);
    var old: SigSet = undefined;
    _ = pthread_sigmask(0, &set, &old);
    defer _ = pthread_sigmask(2, &old, null);
    var off: usize = 0;
    while (off < bytes.len) {
        const n = std.c.write(fd, bytes[off..].ptr, bytes.len - off);
        if (n > 0) {
            off += @intCast(n);
            continue;
        }
        const err = std.c._errno().*;
        if (err == @backingInt(std.c.E.INTR)) continue;
        if (err == @backingInt(std.c.E.AGAIN)) break;
        if (err == @backingInt(std.c.E.PIPE)) _ = sigtimedwait(&set, null, &.{ 0, 0 });
        return -1;
    }
    return @intCast(off);
}

/// A selection we own.
const Selection = struct {
    payload: ?Payload = null,
    source: ?Source = null,
    /// No serial yet: set the selection on the next input event.
    pending_bind: bool = false,
    /// `cancelled` already reported the change the next `selection` repeats.
    cancel_reported: bool = false,

    const Source = union(enum) {
        data: *wl.wl_data_source.Object,
        primary: *wl.zwp_primary_selection_source_v1.Object,

        fn proxy(s: Source) *wl.Proxy {
            return switch (s) {
                inline else => |o| wl.proxy(o),
            };
        }
    };

    fn clear(self: *Selection) void {
        if (self.source) |s| switch (s) {
            inline else => |o| drop(o),
        };
        if (self.payload) |*held| held.deinit();
        self.* = .{};
    }
};

/// A drag from one of our windows. The compositor moves the icon and picks
/// the action; we answer `send`.
const DragSource = struct {
    window: types.WindowId,
    payload: Payload,
    source: *wl.wl_data_source.Object,
    icon: ?*wl.wl_surface.Object = null,
    icon_buffer: ?*wl.wl_buffer.Object = null,
    action: types.DragAction = .none,
};

/// A selection or drag offered by another client, or our own echoed back.
const Offer = struct {
    plat: *Platform,
    obj: union(enum) {
        data: *wl.wl_data_offer.Object,
        primary: *wl.zwp_primary_selection_offer_v1.Object,
    },
    mimes: std.ArrayList([]const u8) = .empty,
    /// The drag action the compositor settled on.
    action: types.DragAction = .none,

    fn create(plat: *Platform, obj: anytype) ?*Offer {
        const o = plat.gpa().create(Offer) catch {
            drop(obj);
            return null;
        };
        o.* = .{ .plat = plat, .obj = if (@TypeOf(obj) == *wl.wl_data_offer.Object) .{ .data = obj } else .{ .primary = obj } };
        wl.listen(obj, o, onOffer);
        return o;
    }

    fn onOffer(self: *Offer, _: anytype, ev: anytype, a: [*]Arg) void {
        if (@TypeOf(ev) == wl.wl_data_offer.Ev and ev == .action) {
            self.action = if (a[0].u == 2) .move else if (a[0].u == 1) .copy else .none;
            return;
        }
        if (ev != .offer) return;
        const copy = self.plat.gpa().dupeSentinel(u8, wl.str(a[0]), 0) catch return;
        self.mimes.append(self.plat.gpa(), copy) catch self.plat.gpa().free(copy);
    }

    fn has(self: *const Offer, mime: []const u8) ?[:0]const u8 {
        for (self.mimes.items) |m| if (std.mem.eql(u8, m, mime)) return z(m);
        return null;
    }

    /// The offered MIME type that serves `mime`, accepting any plain-text
    /// flavour for a text request.
    fn match(self: *const Offer, mime: []const u8) ?[:0]const u8 {
        if (self.has(mime)) |m| return m;
        if (!os.isTextMime(mime)) return null;
        for ([_][]const u8{ types.text_mime, "text/plain", "UTF8_STRING", "STRING", "TEXT" }) |alt| {
            if (self.has(alt)) |m| return m;
        }
        return null;
    }

    fn destroy(self: *Offer) void {
        switch (self.obj) {
            inline else => |o| drop(o),
        }
        for (self.mimes.items) |m| freeZ(self.plat.gpa(), m);
        self.mimes.deinit(self.plat.gpa());
        self.plat.gpa().destroy(self);
    }

    fn fromProxy(p: ?*wl.Proxy) ?*Offer {
        return @ptrCast(@alignCast(wl.c.wl_proxy_get_user_data(p orelse return null)));
    }
};

/// A pending read from another client's selection or drop.
const Read = struct {
    fd: sys.fd_t,
    deadline: u64,
    data: std.ArrayList(u8) = .empty,
    kind: Kind,

    const Kind = union(enum) {
        clip: struct { request: u32, target: types.ClipboardTarget, mime: []u8 },
        drop: struct { window: types.WindowId, offer: *Offer, x: f32, y: f32, mime: []const u8 },
    };

    /// Returns true once the read is over and its event pushed.
    fn service(self: *Read, plat: *Platform, ready: bool, now: u64) bool {
        if (ready and sys.drainInto(self.fd, plat.gpa(), &self.data, clipboard_limit)) return false;
        if (!ready and now < self.deadline) return false;
        const ev = &plat.core.events;
        switch (self.kind) {
            .clip => |c| plat.core.push(.{ .data = .{ .clipboard_data = .{
                .request = c.request,
                .target = c.target,
                .mime = ev.dupe(c.mime) orelse "",
                .bytes = if (ready) ev.dupe(self.data.items) else null,
            } } }),
            .drop => |d| {
                var drop_ev: types.DropEvent = .{ .phase = .drop, .x = d.x, .y = d.y, .mime = ev.dupe(d.mime) orelse "" };
                if (ready) {
                    drop_ev.action = d.offer.action;
                    drop_ev.bytes = ev.dupe(self.data.items);
                    if (std.mem.eql(u8, d.mime, types.uri_list_mime)) {
                        const list = uris.parse(ev.payloadAllocator(), self.data.items) catch uris.List{};
                        drop_ev.paths = list.paths;
                        drop_ev.text = list.text;
                    } else if (os.isTextMime(d.mime)) drop_ev.text = drop_ev.bytes;
                }
                plat.core.push(.{ .window = d.window, .data = .{ .drop = drop_ev } });
                if (ready) switch (d.offer.obj) {
                    .data => |o| if (wl.version(o) >= 3) wl.call(o, .finish, .{}),
                    .primary => {},
                };
            },
        }
        return true;
    }

    fn deinit(self: *Read, plat: *Platform) void {
        sys.closeFd(self.fd);
        self.data.deinit(plat.gpa());
        switch (self.kind) {
            .clip => |c| plat.gpa().free(c.mime),
            .drop => |d| d.offer.destroy(),
        }
    }
};

/// The unwritten tail of a selection we serve.
const Write = struct {
    fd: sys.fd_t,
    bytes: []u8,
    off: usize = 0,
    deadline: u64,

    fn service(self: *Write, ready: bool, now: u64) bool {
        if (!ready) return now >= self.deadline;
        const n = writeNoSigpipe(self.fd, self.bytes[self.off..]);
        if (n < 0) return true;
        self.off += @intCast(n);
        return self.off == self.bytes.len;
    }

    fn deinit(self: *Write, a: std.mem.Allocator) void {
        sys.closeFd(self.fd);
        a.free(self.bytes);
    }
};

const Output = struct {
    plat: *Platform,
    name: u32,
    output: *wl.wl_output.Object,
    xdg: ?*wl.zxdg_output_v1.Object = null,
    info: types.Display,
    name_buf: [64]u8 = undefined,
    desc_buf: [128]u8 = undefined,
    modes: std.ArrayList(types.DisplayMode) = .empty,
    scale: i32 = 1,
    transform: i32 = 0,
    geo: [2]i32 = .{ 0, 0 },
    logical: types.LogicalRect = .{},
    announced: bool = false,

    fn create(plat: *Platform, name: u32, obj: *wl.wl_output.Object) void {
        const o = plat.gpa().create(Output) catch return dropDevice(obj, 3);
        o.* = .{ .plat = plat, .name = name, .output = obj, .info = .{ .id = displayId(name) } };
        plat.outputs.append(plat.gpa(), o) catch {
            plat.gpa().destroy(o);
            return dropDevice(obj, 3);
        };
        wl.listen(obj, o, onOutput);
        o.attach();
    }

    fn attach(self: *Output) void {
        if (self.xdg != null) return;
        const m = self.plat.g.xdg_output orelse return;
        self.xdg = wl.create(m, .get_xdg_output, .{self.output});
        if (self.xdg) |x| wl.listen(x, self, onXdgOutput);
    }

    fn destroy(self: *Output) void {
        dropOpt(&self.xdg);
        dropDevice(self.output, 3);
        self.modes.deinit(self.plat.gpa());
        self.plat.gpa().destroy(self);
    }

    fn onOutput(self: *Output, obj: *wl.wl_output.Object, ev: wl.wl_output.Ev, a: [*]Arg) void {
        switch (ev) {
            .geometry => {
                self.geo = .{ a[0].i, a[1].i };
                self.info.physical_mm = .{ @intCast(@max(0, a[2].i)), @intCast(@max(0, a[3].i)) };
                self.transform = a[7].i;
                if (self.info.description.len == 0) {
                    var buf: [128]u8 = undefined;
                    self.info.description = cstr(&self.desc_buf, std.fmt.bufPrint(&buf, "{s} {s}", .{ wl.str(a[5]), wl.str(a[6]) }) catch "");
                }
            },
            .mode => {
                const mode: types.DisplayMode = .{
                    .width = @intCast(@max(0, a[1].i)),
                    .height = @intCast(@max(0, a[2].i)),
                    .refresh_mhz = @intCast(@max(0, a[3].i)),
                    .current = a[0].u & 1 != 0,
                    .preferred = a[0].u & 2 != 0,
                };
                if (mode.current) for (self.modes.items) |*m| {
                    m.current = false;
                };
                for (self.modes.items) |*m| {
                    if (m.width == mode.width and m.height == mode.height and m.refresh_mhz == mode.refresh_mhz) {
                        m.current = mode.current;
                        m.preferred = m.preferred or mode.preferred;
                        break;
                    }
                } else self.modes.append(self.plat.gpa(), mode) catch {};
                if (wl.version(obj) < 2) self.done();
            },
            .done => self.done(),
            .scale => self.scale = @max(1, a[0].i),
            .name => self.info.name = cstr(&self.name_buf, wl.str(a[0])),
            .description => self.info.description = cstr(&self.desc_buf, wl.str(a[0])),
        }
    }

    fn onXdgOutput(self: *Output, obj: *wl.zxdg_output_v1.Object, ev: wl.zxdg_output_v1.Ev, a: [*]Arg) void {
        switch (ev) {
            .logical_position => {
                self.logical.x = @floatFromInt(a[0].i);
                self.logical.y = @floatFromInt(a[1].i);
            },
            .logical_size => {
                self.logical.width = @floatFromInt(a[0].i);
                self.logical.height = @floatFromInt(a[1].i);
            },
            // From version 3 on, wl_output.done covers xdg_output too.
            .done => if (wl.version(obj) < 3) self.done(),
            .name => if (self.info.name.len == 0) {
                self.info.name = cstr(&self.name_buf, wl.str(a[0]));
            },
            .description => if (wl.version(self.output) < 4) {
                self.info.description = cstr(&self.desc_buf, wl.str(a[0]));
            },
        }
    }

    fn done(self: *Output) void {
        // Announce an output once, complete with its logical geometry.
        if (self.xdg != null and self.logical.width == 0) return;
        var mode: types.DisplayMode = .{ .width = 0, .height = 0, .refresh_mhz = 0 };
        for (self.modes.items, 0..) |m, i| if (m.current or i == 0) {
            mode = m;
        };
        const rotated = @mod(self.transform, 2) == 1;
        const pw: f32 = @floatFromInt(if (rotated) mode.height else mode.width);
        const ph: f32 = @floatFromInt(if (rotated) mode.width else mode.height);
        const s: f32 = @floatFromInt(self.scale);
        self.info.pixels = .{ .width = mode.width, .height = mode.height };
        self.info.refresh_mhz = mode.refresh_mhz;
        self.info.modes = self.modes.items;
        self.info.orientation = switch (@mod(self.transform, 4)) {
            0 => .landscape,
            1 => .portrait,
            2 => .landscape_flipped,
            else => .portrait_flipped,
        };
        if (self.logical.width > 0 and self.logical.height > 0) {
            self.info.bounds = self.logical;
            self.info.scale = if (pw > 0) pw / self.logical.width else s;
        } else {
            self.info.bounds = .{ .x = @floatFromInt(self.geo[0]), .y = @floatFromInt(self.geo[1]), .width = pw / s, .height = ph / s };
            self.info.scale = s;
        }
        self.info.work_area = self.info.bounds;
        const id = displayId(self.name);
        if (self.plat.ready) self.plat.core.push(.{ .data = if (self.announced) .{ .display_changed = id } else .{ .display_added = id } });
        self.announced = true;
        for (self.plat.windows.items) |w| w.rescale();
    }
};

const Axis = struct {
    dx: f32 = 0,
    dy: f32 = 0,
    steps_x: f32 = 0,
    steps_y: f32 = 0,
    source: types.ScrollSource = .wheel,
    stop: bool = false,
    inverted: bool = false,
    any: bool = false,
};

const TouchPoint = struct { id: i32 = 0, win: ?*Window = null, x: f32 = 0, y: f32 = 0 };

const Seat = struct {
    plat: *Platform,
    name: u32,
    seat: *wl.wl_seat.Object,
    pointer: ?*wl.wl_pointer.Object = null,
    keyboard: ?*wl.wl_keyboard.Object = null,
    touch: ?*wl.wl_touch.Object = null,
    data_device: ?*wl.wl_data_device.Object = null,
    primary_device: ?*wl.zwp_primary_selection_device_v1.Object = null,
    text_input: ?*wl.zwp_text_input_v3.Object = null,
    tablet_seat: ?*wl.zwp_tablet_seat_v2.Object = null,
    cursor_shape: ?*wl.wp_cursor_shape_device_v1.Object = null,
    relative: ?*wl.zwp_relative_pointer_v1.Object = null,
    pinch: ?*wl.zwp_pointer_gesture_pinch_v1.Object = null,
    cursor_surface: ?*wl.wl_surface.Object = null,

    focus: ?*Window = null,
    /// The window whose frame the pointer is over; `focus` is null then.
    frame_win: ?*Window = null,
    frame_part: wf.Part = .top,
    frame_hit: wf.Hit = .none,
    x: f32 = 0,
    y: f32 = 0,
    enter_serial: u32 = 0,
    clicks: types.ClickTracker = .{},
    axis: Axis = .{},

    kb_focus: ?*Window = null,
    xkb_keymap: ?*wl.XkbKeymap = null,
    xkb_state: ?*wl.XkbState = null,
    compose: ?*wl.XkbComposeState = null,
    mod_index: [7]u32 = @splat(0xffffffff),
    mods: Modifiers = .{},
    repeat_rate: i32 = 25,
    repeat_delay: i32 = 600,
    repeat_key: u32 = 0,
    repeat_at: u64 = 0,

    ti_focus: ?*Window = null,
    ti_enabled: bool = false,
    preedit: std.ArrayList(u8) = .empty,
    preedit_cursor: [2]i32 = .{ -1, -1 },
    commit: std.ArrayList(u8) = .empty,
    has_commit: bool = false,
    /// Bytes to delete before and after the selection at the next `done`.
    delete_around: [2]u32 = .{ 0, 0 },
    /// The compositor holds surrounding text from us, so an empty field has
    /// to say so.
    sent_surrounding: bool = false,
    preedit_shown: bool = false,

    touches: [10]TouchPoint = @splat(.{}),
    pinch_win: ?*Window = null,

    fresh_offer: ?*Offer = null,
    selection: [2]?*Offer = .{ null, null },
    dnd: struct { offer: ?*Offer = null, win: ?*Window = null, x: f32 = 0, y: f32 = 0, mime: ?[:0]const u8 = null, serial: u32 = 0 } = .{},

    tools: std.ArrayList(*Tool) = .empty,
    next_pen: u32 = 1,
    /// Tablets, pads and their groups, rings and strips, kept to free them.
    tablet_objects: std.ArrayList(*wl.Proxy) = .empty,

    fn create(plat: *Platform, name: u32, obj: *wl.wl_seat.Object) void {
        const s = plat.gpa().create(Seat) catch return dropDevice(obj, 5);
        s.* = .{ .plat = plat, .name = name, .seat = obj };
        plat.seats.append(plat.gpa(), s) catch {
            plat.gpa().destroy(s);
            return dropDevice(obj, 5);
        };
        wl.listen(obj, s, onSeat);
        s.attach();
    }

    /// Create the per-seat objects of the globals bound so far.
    fn attach(self: *Seat) void {
        const g = &self.plat.g;
        if (self.data_device == null) if (g.data_devices) |m| {
            self.data_device = wl.create(m, .get_data_device, .{self.seat});
            if (self.data_device) |d| wl.listen(d, self, onDataDevice);
        };
        if (self.primary_device == null) if (g.primary) |m| {
            self.primary_device = wl.create(m, .get_device, .{self.seat});
            if (self.primary_device) |d| wl.listen(d, self, onDataDevice);
        };
        if (self.text_input == null) if (g.text_input) |m| {
            self.text_input = wl.create(m, .get_text_input, .{self.seat});
            if (self.text_input) |t| wl.listen(t, self, onTextInput);
        };
        if (self.tablet_seat == null) if (g.tablet) |m| {
            self.tablet_seat = wl.create(m, .get_tablet_seat, .{self.seat});
            if (self.tablet_seat) |t| wl.listen(t, self, onTabletSeat);
        };
    }

    fn destroy(self: *Seat) void {
        const plat = self.plat;
        if (plat.serial_seat == self) plat.serial_seat = null;
        self.setPointer(false);
        self.setKeyboard(false);
        self.setTouch(false);
        for (&self.selection) |*o| if (o.*) |offer| {
            offer.destroy();
            o.* = null;
        };
        if (self.fresh_offer) |o| o.destroy();
        if (self.dnd.offer) |o| o.destroy();
        for (self.tools.items) |t| t.destroy();
        self.tools.deinit(plat.gpa());
        for (self.tablet_objects.items) |p| wl.release(p);
        self.tablet_objects.deinit(plat.gpa());
        dropOpt(&self.tablet_seat);
        dropOpt(&self.text_input);
        dropOpt(&self.primary_device);
        if (self.data_device) |d| dropDevice(d, 2);
        dropOpt(&self.cursor_surface);
        self.preedit.deinit(plat.gpa());
        self.commit.deinit(plat.gpa());
        dropDevice(self.seat, 5);
        plat.gpa().destroy(self);
    }

    /// Clear every reference to a window that is going away.
    fn forget(self: *Seat, w: *Window) void {
        if (self.focus == w) self.focus = null;
        self.forgetFrame(w);
        if (self.kb_focus == w) {
            self.kb_focus = null;
            self.repeat_key = 0;
        }
        if (self.ti_focus == w) self.ti_focus = null;
        if (self.pinch_win == w) self.pinch_win = null;
        if (self.dnd.win == w) self.dnd.win = null;
        for (&self.touches) |*t| if (t.win == w) {
            t.win = null;
        };
        for (self.tools.items) |t| if (t.win == w) {
            t.win = null;
        };
    }

    fn forgetFrame(self: *Seat, w: *Window) void {
        if (self.frame_win != w) return;
        self.frame_win = null;
        self.frame_hit = .none;
    }

    fn onSeat(self: *Seat, _: *wl.wl_seat.Object, ev: wl.wl_seat.Ev, a: [*]Arg) void {
        if (ev != .capabilities) return;
        self.setPointer(a[0].u & 1 != 0);
        self.setKeyboard(a[0].u & 2 != 0);
        self.setTouch(a[0].u & 4 != 0);
    }

    // ---- pointer ---------------------------------------------------------

    fn setPointer(self: *Seat, on: bool) void {
        const g = &self.plat.g;
        if (on and self.pointer == null) {
            const p = wl.create(self.seat, .get_pointer, .{}) orelse return;
            self.pointer = p;
            wl.listen(p, self, onPointer);
            if (g.cursor_shape) |m| self.cursor_shape = wl.create(m, .get_pointer, .{p});
            if (g.relative) |m| if (wl.create(m, .get_relative_pointer, .{p})) |r| {
                self.relative = r;
                wl.listen(r, self, onRelative);
            };
            if (g.gestures) |m| if (wl.create(m, .get_pinch_gesture, .{p})) |pinch| {
                self.pinch = pinch;
                wl.listen(pinch, self, onPinch);
            };
        } else if (!on and self.pointer != null) {
            dropOpt(&self.cursor_shape);
            dropOpt(&self.relative);
            dropOpt(&self.pinch);
            dropDevice(self.pointer.?, 3);
            self.pointer = null;
            self.focus = null;
            self.frame_win = null;
        }
    }

    fn onPointer(self: *Seat, obj: *wl.wl_pointer.Object, ev: wl.wl_pointer.Ev, a: [*]Arg) void {
        switch (ev) {
            .enter => {
                self.enter_serial = a[0].u;
                self.x = wl.fixed(a[2]);
                self.y = wl.fixed(a[3]);
                if (self.plat.frameFor(a[1].o)) |f| {
                    self.frame_win = f.w;
                    self.frame_part = f.part;
                    self.frame_hit = f.w.frameHit(self.framePos(f.w));
                    f.w.frameHover(self.frame_hit);
                    return self.applyCursor();
                }
                self.focus = self.plat.windowFor(a[1].o);
                const w = self.focus orelse return;
                w.push(.{ .pointer_enter = .{ .x = self.x, .y = self.y } });
                self.applyCursor();
            },
            .leave => {
                if (self.frame_win) |w| w.frameHover(.none);
                self.frame_win = null;
                self.frame_hit = .none;
                if (self.focus) |w| w.push(.pointer_leave);
                self.focus = null;
            },
            .motion => {
                self.x = wl.fixed(a[1]);
                self.y = wl.fixed(a[2]);
                if (self.frame_win) |w| {
                    const hit = w.frameHit(self.framePos(w));
                    if (hit == self.frame_hit) return;
                    self.frame_hit = hit;
                    w.frameHover(hit);
                    return self.applyCursor();
                }
                if (self.focus) |w| w.push(.{ .pointer_motion = .{ .x = self.x, .y = self.y } });
            },
            .button => {
                self.plat.noteSerial(self, a[0].u);
                if (self.frame_win) |w| return self.frameButton(w, a[2].u, a[3].u == 1);
                const w = self.focus orelse return;
                const code = a[2].u;
                const button: types.MouseButton = switch (code) {
                    0x110 => .left,
                    0x111 => .right,
                    0x112 => .middle,
                    0x113, 0x116 => .back,
                    0x114, 0x115 => .forward,
                    else => .other,
                };
                const down = a[3].u == 1;
                const clicks = if (down) self.clicks.press(button, sys.nowNs(), self.x, self.y) else @max(1, self.clicks.count);
                w.push(.{ .pointer_button = .{ .button = button, .down = down, .x = self.x, .y = self.y, .clicks = clicks, .code = code } });
            },
            .axis => {
                const v = wl.fixed(a[2]);
                if (a[1].u == 0) self.axis.dy += v else self.axis.dx += v;
                self.axis.any = true;
                if (wl.version(obj) < 5) self.flushAxis();
            },
            .frame => self.flushAxis(),
            .axis_source => self.axis.source = switch (a[0].u) {
                0 => .wheel,
                1 => .finger,
                2 => .continuous,
                3 => .wheel_tilt,
                else => .unknown,
            },
            .axis_stop => {
                self.axis.stop = true;
                self.axis.any = true;
            },
            .axis_discrete => {
                const v: f32 = @floatFromInt(a[1].i);
                if (a[0].u == 0) self.axis.steps_y += v else self.axis.steps_x += v;
            },
            .axis_value120 => {
                const v = @as(f32, @floatFromInt(a[1].i)) / 120.0;
                if (a[0].u == 0) self.axis.steps_y += v else self.axis.steps_x += v;
            },
            .axis_relative_direction => self.axis.inverted = a[1].u == 1,
        }
    }

    /// One `.scroll` per pointer frame, then a `stop` when a finger lifts.
    fn flushAxis(self: *Seat) void {
        const ax = self.axis;
        self.axis = .{};
        if (!ax.any) return;
        const w = self.focus orelse return;
        if (ax.dx != 0 or ax.dy != 0 or ax.steps_x != 0 or ax.steps_y != 0) w.push(.{ .scroll = .{
            .dx = ax.dx,
            .dy = ax.dy,
            .steps_x = ax.steps_x,
            .steps_y = ax.steps_y,
            .source = ax.source,
            .inverted = ax.inverted,
            .x = self.x,
            .y = self.y,
        } });
        if (ax.stop) w.push(.{ .scroll = .{ .source = ax.source, .phase = .stop, .inverted = ax.inverted, .x = self.x, .y = self.y } });
    }

    /// The pointer in content coordinates while it is over a frame part.
    fn framePos(self: *const Seat, w: *const Window) types.LogicalPoint {
        const o = w.frame.?.origin(self.frame_part);
        return .{ .x = o.x + self.x, .y = o.y + self.y };
    }

    fn frameButton(self: *Seat, w: *Window, code: u32, down: bool) void {
        const p = self.framePos(w);
        const hit = w.frameHit(p);
        switch (code) {
            0x110 => if (down) {
                w.framePress(self, hit, self.clicks.press(.left, sys.nowNs(), p.x, p.y));
            } else w.frameRelease(hit),
            0x111 => if (down and hit == .caption) w.request(.show_window_menu, .{ self.seat, self.plat.serial, int(p.x), int(p.y) }),
            else => {},
        }
    }

    fn applyCursor(self: *Seat) void {
        const ptr = self.pointer orelse return;
        if (self.frame_win) |w| return self.showCursor(ptr, w, self.frame_hit.cursor());
        const w = self.focus orelse return;
        if (!w.cursor_visible or w.lock == .locked) return wl.call(ptr, .set_cursor, .{ self.enter_serial, null, 0, 0 });
        if (w.customCursor()) |cc| return self.attachCursor(ptr, cc);
        self.showCursor(ptr, w, w.cursor);
    }

    fn showCursor(self: *Seat, ptr: *wl.wl_pointer.Object, w: *const Window, cursor: types.Cursor) void {
        if (self.cursor_shape) |dev| return wl.call(dev, .set_shape, .{ self.enter_serial, shapeOf(cursor) });
        self.attachCursor(ptr, self.plat.cursorBuffer(cursor, w.cursorScale()) orelse return);
    }

    fn attachCursor(self: *Seat, ptr: *wl.wl_pointer.Object, cc: CachedCursor) void {
        if (self.cursor_surface == null) self.cursor_surface = wl.create(self.plat.g.compositor.?, .create_surface, .{});
        const surf = self.cursor_surface orelse return;
        wl.call(surf, .set_buffer_scale, .{cc.scale});
        wl.call(surf, .attach, .{ cc.buffer, 0, 0 });
        wl.call(surf, .damage, .{ 0, 0, std.math.maxInt(i32), std.math.maxInt(i32) });
        wl.call(surf, .commit, .{});
        wl.call(ptr, .set_cursor, .{ self.enter_serial, surf, cc.hot_x, cc.hot_y });
    }

    fn onRelative(self: *Seat, _: *wl.zwp_relative_pointer_v1.Object, _: wl.zwp_relative_pointer_v1.Ev, a: [*]Arg) void {
        const w = self.focus orelse return;
        if (w.lock == .none) return;
        w.push(.{ .relative_motion = .{ .dx = wl.fixed(a[2]), .dy = wl.fixed(a[3]), .dx_unaccel = wl.fixed(a[4]), .dy_unaccel = wl.fixed(a[5]) } });
    }

    fn onPinch(self: *Seat, _: *wl.zwp_pointer_gesture_pinch_v1.Object, ev: wl.zwp_pointer_gesture_pinch_v1.Ev, a: [*]Arg) void {
        switch (ev) {
            .begin => {
                self.pinch_win = self.plat.windowFor(a[2].o);
                if (self.pinch_win) |w| w.push(.{ .pinch = .{ .phase = .begin, .fingers = @intCast(@min(255, a[3].u)) } });
            },
            .update => if (self.pinch_win) |w| w.push(.{ .pinch = .{
                .phase = .update,
                .dx = wl.fixed(a[1]),
                .dy = wl.fixed(a[2]),
                .scale = wl.fixed(a[3]),
                .rotation = wl.fixed(a[4]),
            } }),
            .end => {
                if (self.pinch_win) |w| w.push(.{ .pinch = .{ .phase = if (a[2].i != 0) .cancel else .end } });
                self.pinch_win = null;
            },
        }
    }

    // ---- keyboard ----------------------------------------------------------

    fn setKeyboard(self: *Seat, on: bool) void {
        if (on and self.keyboard == null) {
            self.keyboard = wl.create(self.seat, .get_keyboard, .{});
            if (self.keyboard) |k| wl.listen(k, self, onKeyboard);
        } else if (!on and self.keyboard != null) {
            dropDevice(self.keyboard.?, 3);
            self.keyboard = null;
            self.kb_focus = null;
            self.repeat_key = 0;
            self.freeKeymap();
        }
    }

    fn freeKeymap(self: *Seat) void {
        if (self.compose) |c| wl.xkb.xkb_compose_state_unref.?(c);
        if (self.xkb_state) |s| wl.xkb.xkb_state_unref(s);
        if (self.xkb_keymap) |k| wl.xkb.xkb_keymap_unref(k);
        self.compose = null;
        self.xkb_state = null;
        self.xkb_keymap = null;
    }

    fn loadKeymap(self: *Seat, fd: sys.fd_t, size: u32) void {
        defer sys.closeFd(fd);
        if (size < 2) return;
        const map = std.c.mmap(null, size, .{ .READ = true }, .{ .TYPE = .PRIVATE }, fd, 0);
        if (map == std.c.MAP_FAILED) return;
        defer _ = std.c.munmap(@alignCast(map), size);
        const bytes: [*]const u8 = @ptrCast(map);
        const len = std.mem.indexOfScalar(u8, bytes[0..size], 0) orelse size;
        const km = wl.xkb.xkb_keymap_new_from_buffer(self.plat.xkb_ctx, bytes, len, 1, 0) orelse return;
        const state = wl.xkb.xkb_state_new(km) orelse return wl.xkb.xkb_keymap_unref(km);
        self.freeKeymap();
        self.xkb_keymap = km;
        self.xkb_state = state;
        for ([_][*:0]const u8{ "Shift", "Control", "Mod1", "Mod4", "Lock", "Mod2", "Mod5" }, 0..) |name, i| {
            self.mod_index[i] = wl.xkb.xkb_keymap_mod_get_index(km, name);
        }
        if (self.plat.compose_table) |t| self.compose = wl.xkb.xkb_compose_state_new.?(t, 0);
    }

    fn onKeyboard(self: *Seat, _: *wl.wl_keyboard.Object, ev: wl.wl_keyboard.Ev, a: [*]Arg) void {
        switch (ev) {
            .keymap => if (a[0].u == 1) self.loadKeymap(a[1].h, a[2].u) else sys.closeFd(a[1].h),
            .enter => {
                self.plat.noteSerial(self, a[0].u);
                self.kb_focus = self.plat.windowFor(a[1].o);
                self.repeat_key = 0;
            },
            .leave => {
                if (self.kb_focus) |w| if (!self.mods.eql(.{})) w.push(.{ .modifiers = .{} });
                self.kb_focus = null;
                self.repeat_key = 0;
                if (self.compose) |c| wl.xkb.xkb_compose_state_reset.?(c);
            },
            .key => {
                self.plat.noteSerial(self, a[0].u);
                const code = a[2].u;
                const down = a[3].u == 1;
                self.emitKey(code, down, false);
                if (down) {
                    const repeats = if (self.xkb_keymap) |km| wl.xkb.xkb_keymap_key_repeats(km, code + 8) != 0 else false;
                    if (repeats and self.repeat_rate > 0) {
                        self.repeat_key = code;
                        self.repeat_at = sys.nowNs() + @as(u64, @intCast(@max(0, self.repeat_delay))) * ms;
                    }
                } else if (code == self.repeat_key) self.repeat_key = 0;
            },
            .modifiers => {
                const state = self.xkb_state orelse return;
                _ = wl.xkb.xkb_state_update_mask(state, a[1].u, a[2].u, a[3].u, 0, 0, a[4].u);
                var m: Modifiers = .{};
                inline for (.{ "shift", "ctrl", "alt", "super", "caps_lock", "num_lock", "alt_gr" }, 0..) |field, i| {
                    @field(m, field) = wl.xkb.xkb_state_mod_index_is_active(state, self.mod_index[i], 8) > 0;
                }
                if (!m.eql(self.mods)) {
                    self.mods = m;
                    if (self.kb_focus) |w| w.push(.{ .modifiers = m });
                }
            },
            .repeat_info => {
                self.repeat_rate = a[0].i;
                self.repeat_delay = a[1].i;
                if (self.repeat_rate <= 0) self.repeat_key = 0;
            },
        }
    }

    fn emitKey(self: *Seat, code: u32, down: bool, repeat: bool) void {
        const w = self.kb_focus orelse return;
        const sym = if (self.xkb_state) |s| wl.xkb.xkb_state_key_get_one_sym(s, code + 8) else 0;
        const physical = keymap.fromEvdev(code);
        w.push(.{ .key = .{
            .key = keymap.logical(sym, physical),
            .physical = physical,
            .keysym = sym,
            .scancode = code,
            .down = down,
            .repeat = repeat,
            .mods = self.mods,
        } });
        if (down) self.keyText(w, code, sym);
    }

    /// Text for a pressed key, through the compose table (dead keys) first.
    fn keyText(self: *Seat, w: *Window, code: u32, sym: u32) void {
        if (self.mods.ctrl or self.mods.super) return;
        const state = self.xkb_state orelse return;
        var buf: [64]u8 = undefined;
        var n: c_int = 0;
        if (self.compose) |c| if (wl.xkb.xkb_compose_state_feed.?(c, sym) == 1) {
            switch (wl.xkb.xkb_compose_state_get_status.?(c)) {
                1 => return,
                2 => {
                    n = wl.xkb.xkb_compose_state_get_utf8.?(c, &buf, buf.len);
                    wl.xkb.xkb_compose_state_reset.?(c);
                },
                3 => return wl.xkb.xkb_compose_state_reset.?(c),
                else => {},
            }
        };
        if (n == 0) n = wl.xkb.xkb_state_key_get_utf8(state, code + 8, &buf, buf.len);
        if (n <= 0 or n >= buf.len) return;
        const text = buf[0..@intCast(n)];
        if (text[0] < 0x20 or text[0] == 0x7f) return;
        if (self.plat.core.events.dupe(text)) |t| w.push(.{ .text = t });
    }

    fn repeatDue(self: *Seat, now: u64) void {
        if (self.repeat_key == 0 or now < self.repeat_at) return;
        const period: u64 = std.time.ns_per_s / @as(u64, @intCast(@max(1, self.repeat_rate)));
        var n: u8 = 0;
        while (self.repeat_key != 0 and now >= self.repeat_at and n < 4) : (n += 1) {
            self.emitKey(self.repeat_key, true, true);
            self.repeat_at += period;
        }
        // After a stall, resume the rhythm instead of replaying every missed repeat.
        if (now >= self.repeat_at) self.repeat_at = now + period;
    }

    // ---- touch -------------------------------------------------------------

    fn setTouch(self: *Seat, on: bool) void {
        if (on and self.touch == null) {
            self.touch = wl.create(self.seat, .get_touch, .{});
            if (self.touch) |t| wl.listen(t, self, onTouch);
        } else if (!on and self.touch != null) {
            dropDevice(self.touch.?, 3);
            self.touch = null;
            self.touches = @splat(.{});
        }
    }

    fn onTouch(self: *Seat, _: *wl.wl_touch.Object, ev: wl.wl_touch.Ev, a: [*]Arg) void {
        switch (ev) {
            .down => {
                self.plat.noteSerial(self, a[0].u);
                if (self.plat.frameFor(a[2].o)) |f| {
                    const o = f.w.frame.?.origin(f.part);
                    const hit = f.w.frameHit(.{ .x = o.x + wl.fixed(a[4]), .y = o.y + wl.fixed(a[5]) });
                    if (hit.isButton()) return f.w.frameAction(hit);
                    return f.w.framePress(self, hit, 1);
                }
                const w = self.plat.windowFor(a[2].o) orelse return;
                for (&self.touches) |*t| if (t.win == null) {
                    t.* = .{ .id = a[3].i, .win = w, .x = wl.fixed(a[4]), .y = wl.fixed(a[5]) };
                    return w.push(.{ .touch = .{ .id = @bitCast(t.id), .phase = .down, .x = t.x, .y = t.y } });
                };
            },
            .up => for (&self.touches) |*t| if (t.win != null and t.id == a[2].i) {
                t.win.?.push(.{ .touch = .{ .id = @bitCast(t.id), .phase = .up, .x = t.x, .y = t.y } });
                t.win = null;
            },
            .motion => for (&self.touches) |*t| if (t.win != null and t.id == a[1].i) {
                t.x = wl.fixed(a[2]);
                t.y = wl.fixed(a[3]);
                t.win.?.push(.{ .touch = .{ .id = @bitCast(t.id), .phase = .move, .x = t.x, .y = t.y } });
            },
            .cancel => for (&self.touches) |*t| if (t.win) |w| {
                w.push(.{ .touch = .{ .id = @bitCast(t.id), .phase = .cancel, .x = t.x, .y = t.y } });
                t.win = null;
            },
            else => {},
        }
    }

    // ---- text input --------------------------------------------------------

    fn onTextInput(self: *Seat, ti: *wl.zwp_text_input_v3.Object, ev: wl.zwp_text_input_v3.Ev, a: [*]Arg) void {
        switch (ev) {
            .enter => {
                self.ti_focus = self.plat.windowFor(a[0].o);
                if (self.ti_focus) |w| if (w.text_input) |st| self.sendTextInput(st);
            },
            .leave => {
                if (self.ti_enabled) {
                    wl.call(ti, .disable, .{});
                    wl.call(ti, .commit, .{});
                    self.ti_enabled = false;
                }
                if (self.preedit_shown) if (self.ti_focus) |w| w.push(.{ .preedit = .{ .text = "" } });
                self.preedit_shown = false;
                self.ti_focus = null;
            },
            .preedit_string => {
                self.preedit.clearRetainingCapacity();
                self.preedit.appendSlice(self.plat.gpa(), wl.str(a[0])) catch {};
                self.preedit_cursor = .{ a[1].i, a[2].i };
            },
            .commit_string => {
                self.commit.clearRetainingCapacity();
                self.commit.appendSlice(self.plat.gpa(), wl.str(a[0])) catch {};
                self.has_commit = true;
            },
            .delete_surrounding_text => self.delete_around = .{ a[0].u, a[1].u },
            .done => self.applyIme(),
        }
    }

    /// Apply one text-input `done` in protocol order: the old preedit goes,
    /// surrounding text is deleted, committed text lands, then the new
    /// preedit shows.
    fn applyIme(self: *Seat) void {
        defer {
            self.preedit.clearRetainingCapacity();
            self.preedit_cursor = .{ -1, -1 };
            self.commit.clearRetainingCapacity();
            self.has_commit = false;
            self.delete_around = .{ 0, 0 };
        }
        const w = self.ti_focus orelse return;
        const ev = &self.plat.core.events;
        const has_preedit = self.preedit.items.len > 0;
        const deletes = self.delete_around[0] > 0 or self.delete_around[1] > 0;
        if (self.preedit_shown and (!has_preedit or self.has_commit or deletes)) {
            w.push(.{ .preedit = .{ .text = "" } });
            self.preedit_shown = false;
        }
        if (deletes) w.push(.{ .delete_surrounding = .{ .before = self.delete_around[0], .after = self.delete_around[1] } });
        if (self.has_commit and self.commit.items.len > 0) if (ev.dupe(self.commit.items)) |t| w.push(.{ .text = t });
        if (has_preedit) if (ev.dupe(self.preedit.items)) |t| {
            const b = self.preedit_cursor[0];
            const e = self.preedit_cursor[1];
            const valid = b >= 0 and e >= b and e <= t.len;
            w.push(.{ .preedit = .{ .text = t, .cursor_begin = if (valid) @intCast(b) else null, .cursor_end = if (valid) @intCast(e) else null } });
            self.preedit_shown = true;
        };
    }

    fn sendTextInput(self: *Seat, state: ?types.TextInputState) void {
        const ti = self.text_input orelse return;
        const st = state orelse {
            if (!self.ti_enabled) return;
            wl.call(ti, .disable, .{});
            wl.call(ti, .commit, .{});
            self.ti_enabled = false;
            return;
        };
        if (!self.ti_enabled) {
            wl.call(ti, .enable, .{}); // resets all state
            self.sent_surrounding = false;
        }
        self.ti_enabled = true;
        if (st.surrounding.len > 0 or self.sent_surrounding) {
            var buf: [4000]u8 = undefined;
            // A selection too big for the protocol sends no context rather
            // than offsets that do not match the text.
            const w = surroundingWindow(st.surrounding, st.cursor, st.anchor, buf.len - 1) orelse SurroundingWindow{};
            const s = cstr(&buf, st.surrounding[w.start..w.end]);
            self.sent_surrounding = s.len > 0;
            const cursor: u32 = @intCast(@min(st.cursor -| w.start, s.len));
            const anchor: u32 = @intCast(@min(st.anchor -| w.start, s.len));
            wl.call(ti, .set_surrounding_text, .{ s, cursor, anchor });
        }
        const hint: u32, const purpose: u32 = switch (st.purpose) {
            .normal => .{ 0, 0 },
            .password => .{ 0x40 | 0x80, 8 },
            .email => .{ 0, 6 },
            .url => .{ 0, 5 },
            .number => .{ 0, 3 },
            .phone => .{ 0, 4 },
            .terminal => .{ 0, 13 },
            .multiline => .{ 0x200, 0 },
        };
        wl.call(ti, .set_content_type, .{ hint, purpose });
        const c = st.caret;
        wl.call(ti, .set_cursor_rectangle, .{ int(c.x), int(c.y), @max(1, int(c.width)), @max(1, int(c.height)) });
        wl.call(ti, .commit, .{});
    }

    // ---- selections and drag and drop ----------------------------------------

    fn onDataDevice(self: *Seat, dev: anytype, ev: anytype, a: [*]Arg) void {
        const is_data = @TypeOf(dev) == *wl.wl_data_device.Object;
        const target: types.ClipboardTarget = if (is_data) .clipboard else .primary;
        if (ev == .data_offer) {
            if (self.fresh_offer) |o| o.destroy();
            const p = a[0].o orelse return;
            self.fresh_offer = if (is_data) Offer.create(self.plat, @as(*wl.wl_data_offer.Object, @ptrCast(p))) else Offer.create(self.plat, @as(*wl.zwp_primary_selection_offer_v1.Object, @ptrCast(p)));
        } else if (ev == .selection) {
            const offer = self.claim(a[0].o);
            const slot = &self.selection[@backingInt(target)];
            const was_set = slot.* != null;
            if (slot.*) |old| old.destroy();
            slot.* = offer;
            // Focus changes resend the selection; an empty one replacing nothing is no change.
            if (offer == null and !was_set) return;
            // Compositors cancel the old source before announcing a new
            // selection, so while ours is live the offer is our own echo.
            const sel = &self.plat.selections[@backingInt(target)];
            if (offer != null and sel.source != null and !sel.pending_bind) return;
            if (sel.cancel_reported) {
                sel.cancel_reported = false;
            } else self.plat.core.push(.{ .data = .{ .clipboard_changed = target } });
        } else if (is_data) self.onDrag(ev, a);
    }

    fn claim(self: *Seat, p: ?*wl.Proxy) ?*Offer {
        const offer = Offer.fromProxy(p) orelse return null;
        if (self.fresh_offer == offer) self.fresh_offer = null;
        return offer;
    }

    fn onDrag(self: *Seat, ev: wl.wl_data_device.Ev, a: [*]Arg) void {
        switch (ev) {
            .enter => {
                self.endDrag();
                const serial = a[0].u;
                self.dnd = .{ .offer = self.claim(a[4].o), .win = self.plat.windowFor(a[1].o), .x = wl.fixed(a[2]), .y = wl.fixed(a[3]) };
                const offer = self.dnd.offer orelse return;
                self.dnd.serial = serial;
                const o = offer.obj.data;
                const w = self.dnd.win orelse return wl.call(o, .accept, .{ serial, null });
                if (w.accept_drops) if (w.win.pickDropType(offer.mimes.items)) |i| {
                    self.dnd.mime = z(offer.mimes.items[i]);
                };
                w.win.drop_action = .copy;
                self.answerDrag(.copy);
                if (self.dnd.mime != null) w.push(.{ .drop = .{ .phase = .enter, .x = self.dnd.x, .y = self.dnd.y, .mimes = self.plat.core.events.dupeList(offer.mimes.items) } });
            },
            .motion => {
                self.dnd.x = wl.fixed(a[1]);
                self.dnd.y = wl.fixed(a[2]);
                if (self.dnd.mime != null) if (self.dnd.win) |w| w.push(.{ .drop = .{ .phase = .motion, .x = self.dnd.x, .y = self.dnd.y } });
            },
            .leave => {
                if (self.dnd.mime != null) if (self.dnd.win) |w| w.push(.{ .drop = .{ .phase = .leave, .x = self.dnd.x, .y = self.dnd.y } });
                self.endDrag();
            },
            .drop => {
                const offer = self.dnd.offer orelse return;
                const w = self.dnd.win orelse return;
                const mime = self.dnd.mime orelse return;
                // The read owns the offer now; the `leave` that follows is no cancel.
                if (self.plat.startRead(offer, mime, .{ .drop = .{ .window = w.win.id, .offer = offer, .x = self.dnd.x, .y = self.dnd.y, .mime = mime } })) {
                    self.dnd = .{};
                } else self.endDrag();
            },
            else => {},
        }
    }

    /// Tell the source what a drop here would do.
    fn answerDrag(self: *Seat, action: types.DragAction) void {
        const offer = self.dnd.offer orelse return;
        const o = offer.obj.data;
        const mime = if (action == .none) null else self.dnd.mime;
        wl.call(o, .accept, .{ self.dnd.serial, mime });
        if (wl.version(o) < 3) {
            offer.action = if (mime == null) .none else .copy;
            return;
        }
        // Prefer the action asked for, but let the source fall back to a copy.
        if (mime == null) return wl.call(o, .set_actions, .{ 0, 0 });
        if (action == .move) return wl.call(o, .set_actions, .{ 1 | 2, 2 });
        wl.call(o, .set_actions, .{ 1, 1 });
    }

    fn endDrag(self: *Seat) void {
        if (self.dnd.offer) |o| o.destroy();
        self.dnd = .{};
    }

    // ---- tablets -------------------------------------------------------------

    fn onTabletSeat(self: *Seat, _: *wl.zwp_tablet_seat_v2.Object, ev: wl.zwp_tablet_seat_v2.Ev, a: [*]Arg) void {
        const p = a[0].o orelse return;
        switch (ev) {
            .tool_added => {
                const tool = self.plat.gpa().create(Tool) catch return wl.release(p);
                tool.* = .{ .seat = self, .obj = @ptrCast(p), .ev = .{ .pen = self.next_pen, .phase = .motion } };
                self.next_pen +%= 1;
                self.tools.append(self.plat.gpa(), tool) catch {
                    self.plat.gpa().destroy(tool);
                    return wl.release(p);
                };
                wl.listen(tool.obj, tool, Tool.onTool);
                if (self.plat.g.cursor_shape) |m| tool.cursor = wl.create(m, .get_tablet_tool_v2, .{tool.obj});
            },
            .tablet_added, .pad_added => {
                self.tablet_objects.append(self.plat.gpa(), p) catch return wl.release(p);
                wl.adopt(p, &self.tablet_objects, self.plat.gpa());
            },
        }
    }
};

const Tool = struct {
    seat: *Seat,
    obj: *wl.zwp_tablet_tool_v2.Object,
    cursor: ?*wl.wp_cursor_shape_device_v1.Object = null,
    win: ?*Window = null,
    ev: types.PenEvent,
    pending: struct { in: bool = false, out: bool = false, down: bool = false, up: bool = false, motion: bool = false } = .{},
    buttons: [4]struct { button: u8, down: bool } = undefined,
    n_buttons: u8 = 0,

    fn destroy(self: *Tool) void {
        dropOpt(&self.cursor);
        wl.destroy(self.obj, .destroy);
        self.seat.plat.gpa().destroy(self);
    }

    fn onTool(self: *Tool, _: *wl.zwp_tablet_tool_v2.Object, ev: wl.zwp_tablet_tool_v2.Ev, a: [*]Arg) void {
        switch (ev) {
            .type => self.ev.tool = switch (a[0].u) {
                0x141 => .eraser,
                0x142 => .brush,
                0x143 => .pencil,
                0x144 => .airbrush,
                0x145 => .finger,
                0x146 => .mouse,
                0x147 => .lens,
                else => .pen,
            },
            .removed => {
                const tools = &self.seat.tools;
                for (tools.items, 0..) |t, i| if (t == self) {
                    _ = tools.swapRemove(i);
                    break;
                };
                self.destroy();
            },
            .proximity_in => {
                self.seat.plat.noteSerial(self.seat, a[0].u);
                self.win = self.seat.plat.windowFor(a[2].o);
                self.pending.in = true;
                if (self.cursor) |c| if (self.win) |w| wl.call(c, .set_shape, .{ a[0].u, shapeOf(w.cursor) });
            },
            .proximity_out => self.pending.out = true,
            .down => {
                self.seat.plat.noteSerial(self.seat, a[0].u);
                self.pending.down = true;
            },
            .up => self.pending.up = true,
            .motion => {
                self.ev.x = wl.fixed(a[0]);
                self.ev.y = wl.fixed(a[1]);
                self.pending.motion = true;
            },
            .pressure => self.axisChanged(&self.ev.pressure, @as(f32, @floatFromInt(a[0].u)) / 65535.0),
            .distance => self.axisChanged(&self.ev.distance, @as(f32, @floatFromInt(a[0].u)) / 65535.0),
            .tilt => {
                self.axisChanged(&self.ev.tilt_x, wl.fixed(a[0]));
                self.axisChanged(&self.ev.tilt_y, wl.fixed(a[1]));
            },
            .rotation => self.axisChanged(&self.ev.rotation, wl.fixed(a[0])),
            .slider => self.axisChanged(&self.ev.slider, @as(f32, @floatFromInt(a[0].i)) / 65535.0),
            .button => if (self.n_buttons < self.buttons.len) {
                self.seat.plat.noteSerial(self.seat, a[0].u);
                const b: u8 = switch (a[1].u) {
                    0x14b => 1,
                    0x14c => 2,
                    0x149 => 3,
                    else => @truncate(a[1].u),
                };
                self.buttons[self.n_buttons] = .{ .button = b, .down = a[2].u == 1 };
                self.n_buttons += 1;
            },
            .frame => self.flush(),
            else => {},
        }
    }

    fn axisChanged(self: *Tool, field: *f32, v: f32) void {
        field.* = v;
        self.pending.motion = true;
    }

    /// Emit one tablet frame in the order a pen moves through it.
    fn flush(self: *Tool) void {
        const p = self.pending;
        const n = self.n_buttons;
        self.pending = .{};
        self.n_buttons = 0;
        const w = self.win orelse return;
        if (p.in) self.emit(w, .proximity_in);
        if (p.down) self.emit(w, .down);
        if (p.motion) self.emit(w, .motion);
        for (self.buttons[0..n]) |b| {
            self.ev.button = b.button;
            self.emit(w, if (b.down) .button_down else .button_up);
        }
        if (p.up) self.emit(w, .up);
        if (p.out) {
            self.emit(w, .proximity_out);
            self.win = null;
        }
    }

    fn emit(self: *Tool, w: *Window, phase: types.PenPhase) void {
        var e = self.ev;
        e.phase = phase;
        w.push(.{ .pen = e });
    }
};

/// cursor-shape-v1 enum value for a cursor: its position in the protocol's
/// shape list, which uses the same names.
fn shapeOf(cursor: types.Cursor) u32 {
    const names = [_][]const u8{ "default", "context_menu", "help", "pointer", "progress", "wait", "cell", "crosshair", "text", "vertical_text", "alias", "copy", "move", "no_drop", "not_allowed", "grab", "grabbing", "e_resize", "n_resize", "ne_resize", "nw_resize", "s_resize", "se_resize", "sw_resize", "w_resize", "ew_resize", "ns_resize", "nesw_resize", "nwse_resize", "col_resize", "row_resize", "all_scroll", "zoom_in", "zoom_out" };
    const table = comptime blk: {
        @setEvalBranchQuota(20_000);
        const fields = @typeInfo(types.Cursor).@"enum".field_names;
        var t: [fields.len]u32 = undefined;
        for (fields, 0..) |f, i| {
            t[i] = for (names, 1..) |n, v| {
                if (std.mem.eql(u8, n, f)) break v;
            } else @compileError("no cursor shape for " ++ f);
        }
        break :blk t;
    };
    return table[@backingInt(cursor)];
}

pub const Window = struct {
    plat: *Platform,
    win: *os.Window,
    surface: *wl.wl_surface.Object,
    /// The window role. Null while the window is hidden: xdg-shell has no
    /// request to hide a window, so `setVisible(false)` takes the role away
    /// and `setVisible(true)` builds it again on the same surface.
    xdg_surface: ?*wl.xdg_surface.Object = null,
    toplevel: ?*wl.xdg_toplevel.Object = null,
    decoration: ?*wl.zxdg_toplevel_decoration_v1.Object = null,
    viewport: ?*wl.wp_viewport.Object = null,
    fractional: ?*wl.wp_fractional_scale_v1.Object = null,
    frame_cb: ?*wl.wl_callback.Object = null,
    token: ?*wl.xdg_activation_token_v1.Object = null,
    locked: ?*wl.zwp_locked_pointer_v1.Object = null,
    confined: ?*wl.zwp_confined_pointer_v1.Object = null,

    configured: bool = false,
    /// The first configure's size waits for the compositor's scale (see
    /// `show`), so the app lays out once, at the right scale.
    holding: bool = false,
    held_first: bool = false,
    pending: struct { width: i32 = 0, height: i32 = 0, states: u32 = 0, bounds: [2]i32 = .{ 0, 0 } } = .{},
    /// The size the application asked for, used when the compositor leaves it to us.
    wanted: types.LogicalSize,
    logical: types.LogicalSize,
    min_size: ?types.LogicalSize = null,
    max_size: ?types.LogicalSize = null,
    resizable: bool = true,
    decorations: types.Decorations,
    /// The compositor draws the frame. Assumed while a decoration manager
    /// exists and has not answered yet, so no frame flashes up first.
    server_decorated: bool = false,
    reported: struct { logical: types.LogicalSize = .{ .width = 0, .height = 0 }, scale: f32 = 0, decorations: ?bool = null } = .{},
    /// zer0's own frame, while `framed()`.
    frame: ?*wf.Frame = null,
    frame_mode: wf.Mode = .normal,
    frame_hover: wf.Hit = .none,
    frame_pressed: wf.Hit = .none,
    /// Building the frame failed; the application has to draw one.
    frame_failed: bool = false,
    /// The window geometry last sent; once sent it has to be kept current.
    geometry: ?wf.Box = null,
    /// Frame insets included in the size limits last sent.
    limit_insets: wf.Insets = .{},
    title: [256]u8 = undefined,
    title_len: usize = 0,
    /// Scales the compositor prefers, 0 until announced, and our guess before.
    fractional_120: u32 = 0,
    buffer_scale: i32 = 0,
    guess: f32 = 0,
    applied_buffer_scale: i32 = 1,
    entered: std.ArrayList(u32) = .empty,
    accept_drops: bool,
    cursor: types.Cursor = .default,
    cursor_visible: bool = true,
    cursor_image: ?types.CursorImage = null,
    cursor_buffer: ?CachedCursor = null,
    icon: ?*wl.xdg_toplevel_icon_v1.Object = null,
    icon_buffers: std.ArrayList(*wl.wl_buffer.Object) = .empty,
    parent: ?*Window = null,
    /// The mode to ask for when the window is shown.
    start_mode: types.WindowMode,
    app_id: [256]u8 = undefined,
    app_id_len: usize = 0,
    lock: types.PointerLock = .none,
    text_input: ?types.TextInputState = null,
    surrounding: std.ArrayList(u8) = .empty,
    activate_on_map: bool = false,
    /// xdg-foreign export of the toplevel, for portal dialogs' parent
    /// handle. Made in `show`, dropped with the role.
    exported: ?*wl.zxdg_exported_v2.Object = null,
    export_handle: [128]u8 = undefined,
    export_len: usize = 0,
    idle_inhibitor: ?*wl.zwp_idle_inhibitor_v1.Object = null,
    /// Blur what is behind the window, within corners of this radius.
    blur_behind: bool = false,
    /// A picture was asked for since it was last configured anew.
    drawn: bool = false,
    corner_radius: f32 = 0,
    background_effect: ?*wl.ext_background_effect_surface_v1.Object = null,
    kde_blur: ?*wl.org_kde_kwin_blur.Object = null,
    blurred: BlurShape = .{ 0, 0, 0 },

    fn push(self: *Window, data: Event.Data) void {
        self.plat.core.push(.{ .window = self.win.id, .data = data });
    }

    pub fn create(plat: *Platform, win: *os.Window, options: types.WindowOptions) !*Window {
        const g = &plat.g;
        const surface = wl.create(g.compositor.?, .create_surface, .{}) orelse return error.BackendFailed;
        errdefer wl.destroy(surface, .destroy);
        const self = try plat.gpa().create(Window);
        errdefer plat.gpa().destroy(self);
        self.* = .{
            .plat = plat,
            .win = win,
            .surface = surface,
            .wanted = options.size,
            .logical = options.size,
            .min_size = options.min_size,
            .max_size = options.max_size,
            .resizable = options.resizable,
            .decorations = options.decorations,
            .accept_drops = options.accept_drops,
            .start_mode = options.mode,
            .blur_behind = options.blur_behind,
            .corner_radius = options.corner_radius,
        };
        self.title_len = cstr(&self.title, options.title).len;
        self.app_id_len = cstr(&self.app_id, options.app_id orelse plat.core.app_id).len;
        if (plat.core.findWindow(options.parent)) |parent| self.parent = parent.impl.wayland;
        try plat.windows.append(plat.gpa(), self);
        errdefer _ = plat.windows.pop();
        wl.listen(surface, self, onSurface);
        if (g.viewporter) |m| self.viewport = wl.create(m, .get_viewport, .{surface});
        if (self.viewport != null) if (g.fractional) |m| {
            self.fractional = wl.create(m, .get_fractional_scale, .{surface});
            if (self.fractional) |f| wl.listen(f, self, onFractional);
        };
        errdefer {
            dropOpt(&self.fractional);
            dropOpt(&self.viewport);
        }
        if (self.blur_behind) self.startBlur();
        errdefer self.dropBlur();
        self.guessScale();
        if (options.visible) {
            self.activate_on_map = sys.env("XDG_ACTIVATION_TOKEN") != null;
            try self.show();
        } else _ = self.reportSize();
        return self;
    }

    /// Give the surface its window role and wait for the first configure, so
    /// the window knows its real size and scale before a frame is drawn.
    fn show(self: *Window) !void {
        if (self.toplevel != null) return;
        const g = &self.plat.g;
        self.dropFrameCallback();
        self.configured = false;
        self.pending = .{};
        self.geometry = null;
        self.limit_insets = .{};
        // A surface must have no buffer when it gets its role.
        wl.call(self.surface, .attach, .{ null, 0, 0 });
        wl.call(self.surface, .commit, .{});
        const xs = wl.create(g.wm_base.?, .get_xdg_surface, .{self.surface}) orelse return error.BackendFailed;
        const top = wl.create(xs, .get_toplevel, .{}) orelse {
            wl.destroy(xs, .destroy);
            return error.BackendFailed;
        };
        self.xdg_surface = xs;
        self.toplevel = top;
        wl.listen(xs, self, onXdgSurface);
        wl.listen(top, self, onToplevel);
        if (g.decorations) |m| {
            self.decoration = wl.create(m, .get_toplevel_decoration, .{top});
            if (self.decoration) |d| wl.listen(d, self, onDecoration);
            self.server_decorated = self.decoration != null;
            self.requestDecorations();
        }
        var buf: [256]u8 = undefined;
        self.request(.set_title, .{cstr(&buf, self.title[0..self.title_len])});
        self.request(.set_app_id, .{cstr(&buf, self.app_id[0..self.app_id_len])});
        self.sendParent();
        for (self.plat.windows.items) |w| if (w.parent == self) w.sendParent();
        if (g.exporter) |e| {
            self.exported = wl.create(e, .export_toplevel, .{self.surface});
            if (self.exported) |x| wl.listen(x, self, onExported);
        }
        self.sendSizeLimits();
        if (self.icon != null) self.sendIcon();
        switch (self.start_mode) {
            .maximized => self.request(.set_maximized, .{}),
            .fullscreen => self.request(.set_fullscreen, .{null}),
            .normal, .minimized => {},
        }
        // A compositor that announces scales may do so just after the first
        // configure; reporting that configure at a guessed scale would make
        // the app lay out twice (and draw its first frame blurry).
        self.holding = self.scaleComing();
        self.held_first = false;
        wl.call(self.surface, .commit, .{});
        _ = wl.c.wl_display_roundtrip(self.plat.display);
        // A busy compositor answers later, and drawing before that is an error.
        if (!self.configured) self.awaitUntil(configure_wait_ns, isConfigured);
        if (self.holding) self.awaitUntil(scale_wait_ns, hasScale);
        self.releaseHold();
        if (self.start_mode == .minimized) self.request(.set_minimized, .{});
    }

    /// The compositor can announce a scale for this surface, has not yet,
    /// and the guess may be wrong: with one output it is that output's
    /// scale, which is what the compositor would say (sway, for one, only
    /// says once the window is mapped, so waiting would only delay it).
    fn scaleComing(self: *const Window) bool {
        if (self.fractional_120 != 0 or self.buffer_scale != 0) return false;
        if (self.fractional == null and wl.version(self.surface) < 6) return false;
        var outputs: usize = 0;
        for (self.plat.outputs.items) |o| outputs += @intFromBool(o.announced);
        return outputs > 1;
    }

    fn isConfigured(self: *const Window) bool {
        return self.configured;
    }

    /// The compositor told its preferred scale.
    fn hasScale(self: *const Window) bool {
        return self.fractional_120 != 0 or self.buffer_scale != 0;
    }

    /// Dispatch the display's events until `done` or until `limit_ns` passes.
    /// Only this connection is read; everything else waits for the next
    /// `pump`.
    fn awaitUntil(self: *Window, limit_ns: u64, comptime done: fn (*const Window) bool) void {
        const d = self.plat.display;
        const deadline = sys.nowNs() +| limit_ns;
        while (!done(self)) {
            const now = sys.nowNs();
            if (now >= deadline) return;
            while (wl.c.wl_display_prepare_read(d) != 0) {
                if (wl.c.wl_display_dispatch_pending(d) < 0) return;
            }
            if (done(self)) {
                wl.c.wl_display_cancel_read(d);
                return;
            }
            _ = wl.c.wl_display_flush(d);
            var fds = [_]sys.pollfd{.{ .fd = wl.c.wl_display_get_fd(d), .events = sys.POLL.IN, .revents = 0 }};
            _ = sys.pollFds(&fds, deadline - now);
            if (fds[0].revents & (sys.POLL.IN | sys.POLL.HUP | sys.POLL.ERR) != 0) {
                if (wl.c.wl_display_read_events(d) < 0) return;
            } else wl.c.wl_display_cancel_read(d);
            if (wl.c.wl_display_dispatch_pending(d) < 0) return;
        }
    }

    /// Report what the held first configure set, at the scale known now.
    fn releaseHold(self: *Window) void {
        if (!self.holding) return;
        self.holding = false;
        if (!self.configured) return;
        const resized = self.updateScale();
        self.syncFrame(!resized);
        if (self.held_first) {
            self.held_first = false;
            self.push(.frame);
        }
    }

    /// Take the role away. The surface, and so the application's swapchain,
    /// stays; whatever it still presents is not shown.
    fn hide(self: *Window) void {
        if (self.toplevel == null) return;
        const mode = self.win.state.mode;
        self.start_mode = if (mode == .minimized) .normal else mode;
        self.dropRole();
        wl.call(self.surface, .attach, .{ null, 0, 0 });
        wl.call(self.surface, .commit, .{});
        if (self.win.state.focused) self.push(.{ .focus = false });
        self.push(.{ .visible = false });
    }

    /// Have the compositor take over what was set on the surface. Before the
    /// first picture it goes with that: GNOME takes a commit without one for
    /// the answer to its configure, and then misses it at the first picture.
    fn commitState(self: *Window) void {
        if (self.configured and self.drawn) wl.call(self.surface, .commit, .{});
    }

    fn dropRole(self: *Window) void {
        self.dropFrameCallback();
        if (self.frame) |f| {
            for (self.plat.seats.items) |seat| seat.forgetFrame(self);
            f.destroy();
        }
        self.frame = null;
        self.frame_hover = .none;
        self.frame_pressed = .none;
        self.configured = false;
        self.drawn = false;
        dropOpt(&self.token);
        dropOpt(&self.exported);
        self.export_len = 0;
        dropOpt(&self.decoration);
        dropOpt(&self.toplevel);
        dropOpt(&self.xdg_surface);
    }

    fn dropFrameCallback(self: *Window) void {
        if (self.frame_cb) |cb| wl.release(cb);
        self.frame_cb = null;
    }

    /// A toplevel request, skipped while the window is hidden.
    fn request(self: *const Window, comptime req: wl.xdg_toplevel.Req, args: anytype) void {
        if (self.toplevel) |t| wl.call(t, req, args);
    }

    pub fn destroy(self: *Window) void {
        const plat = self.plat;
        if (plat.drag) |d| if (d.window == self.win.id) plat.endDrag(.none);
        for (plat.seats.items) |s| {
            if (s.ti_focus == self and s.ti_enabled) s.sendTextInput(null);
            s.forget(self);
        }
        for (plat.windows.items, 0..) |w, i| if (w == self) {
            _ = plat.windows.swapRemove(i);
            break;
        };
        for (plat.windows.items) |w| if (w.parent == self) {
            w.parent = null;
        };
        dropOpt(&self.locked);
        dropOpt(&self.confined);
        dropOpt(&self.idle_inhibitor);
        self.dropBlur();
        dropOpt(&self.fractional);
        dropOpt(&self.viewport);
        self.dropRole();
        self.dropIcon();
        self.dropCursorImage();
        wl.destroy(self.surface, .destroy);
        _ = wl.c.wl_display_flush(plat.display);
        self.entered.deinit(plat.gpa());
        self.surrounding.deinit(plat.gpa());
        plat.gpa().destroy(self);
    }

    pub fn nativeSurface(self: *Window) types.NativeSurface {
        return .{ .wayland = .{ .display = @ptrCast(self.plat.display), .surface = @ptrCast(self.surface) } };
    }

    // ---- configure ---------------------------------------------------------

    fn onToplevel(self: *Window, _: *wl.xdg_toplevel.Object, ev: wl.xdg_toplevel.Ev, a: [*]Arg) void {
        switch (ev) {
            .configure => {
                self.pending.width = a[0].i;
                self.pending.height = a[1].i;
                self.pending.states = 0;
                if (a[2].a) |arr| if (arr.data) |data| {
                    for (0..arr.size / 4) |i| {
                        const s = std.mem.readInt(u32, data[i * 4 ..][0..4], .little);
                        if (s < 32) self.pending.states |= @as(u32, 1) << @intCast(s);
                    }
                };
            },
            .close => self.push(.close_requested),
            .configure_bounds => self.pending.bounds = .{ a[0].i, a[1].i },
            .wm_capabilities => {},
        }
    }

    fn has(self: *const Window, state: u5) bool {
        return self.pending.states & (@as(u32, 1) << state) != 0;
    }

    fn onXdgSurface(self: *Window, xs: *wl.xdg_surface.Object, _: wl.xdg_surface.Ev, a: [*]Arg) void {
        wl.call(xs, .ack_configure, .{a[0].u});
        const first = !self.configured;
        self.configured = true;
        const st = self.win.state;
        const activated = self.has(4);
        var mode: types.WindowMode = if (self.has(2)) .fullscreen else if (self.has(1)) .maximized else .normal;
        if (st.mode == .minimized and !activated) mode = .minimized;
        const tiled = self.pending.states & tiled_states != 0;
        self.frame_mode = if (self.has(2)) .fullscreen else if (self.has(1)) .maximized else if (tiled) .tiled else .normal;
        // Configured sizes are window geometry, which includes our frame.
        const ins = self.frameInsets();
        const fx: f32 = @floatFromInt(ins.left + ins.right);
        const fy: f32 = @floatFromInt(ins.top + ins.bottom);
        if (self.pending.width > 0 and self.pending.height > 0) {
            const size: types.LogicalSize = .{
                .width = @max(1, @as(f32, @floatFromInt(self.pending.width)) - fx),
                .height = @max(1, @as(f32, @floatFromInt(self.pending.height)) - fy),
            };
            self.logical = if (mode == .normal and !tiled) self.clamp(size) else size;
        } else {
            var size = self.clamp(self.wanted);
            if (self.pending.bounds[0] > 0) size.width = @max(1, @min(size.width, @as(f32, @floatFromInt(self.pending.bounds[0])) - fx));
            if (self.pending.bounds[1] > 0) size.height = @max(1, @min(size.height, @as(f32, @floatFromInt(self.pending.bounds[1])) - fy));
            self.logical = size;
        }
        const resized = if (self.holding) false else self.updateScale();
        self.syncBlur();
        self.reportDecorations();
        if (mode != st.mode) self.push(.{ .mode = mode });
        const visible = !self.has(9);
        if (first or visible != st.visible) self.push(.{ .visible = visible });
        if (activated != st.focused) self.push(.{ .focus = activated });
        // A new size reaches the screen with the application's next frame;
        // anything else the frame shows needs a commit of its own.
        if (!self.holding) self.syncFrame(!resized);
        if (first) {
            if (self.activate_on_map) self.useStartupToken();
            if (self.holding) self.held_first = true else self.push(.frame);
        }
    }

    fn clamp(self: *const Window, size: types.LogicalSize) types.LogicalSize {
        var s = size;
        if (self.min_size) |m| {
            s.width = @max(s.width, m.width);
            s.height = @max(s.height, m.height);
        }
        if (self.max_size) |m| {
            if (m.width > 0) s.width = @min(s.width, m.width);
            if (m.height > 0) s.height = @min(s.height, m.height);
        }
        return .{ .width = @max(1, @round(s.width)), .height = @max(1, @round(s.height)) };
    }

    /// An output's scale worked out from its sizes (1.5005862 for 1.5) on
    /// the 1/120 steps the fractional-scale protocol speaks in, so the
    /// compositor's own value later is no change.
    fn in120ths(x: f32) f32 {
        return @max(1.0 / 120.0, @round(x * 120) / 120);
    }

    /// Before the compositor says, assume the first output's scale so the
    /// first frame is already sharp on single-monitor systems.
    fn guessScale(self: *Window) void {
        for (self.plat.outputs.items) |o| if (o.announced) {
            self.guess = if (self.fractional != null) in120ths(o.info.scale) else @floatFromInt(o.scale);
            return;
        };
    }

    fn scale(self: *const Window) f32 {
        if (self.fractional_120 != 0) return @as(f32, @floatFromInt(self.fractional_120)) / 120.0;
        // Until the fractional scale comes, the outputs' own fractional
        // scale is a better answer than the integer one rounded up from it:
        // switching to 2 and back to 1.5 would lay the window out twice.
        if (self.fractional != null) {
            var best: f32 = 0;
            for (self.entered.items) |name| if (self.plat.output(name)) |o| {
                best = @max(best, in120ths(o.info.scale));
            };
            if (best > 0) return best;
            if (self.guess > 0) return self.guess;
        }
        if (self.buffer_scale != 0) return @floatFromInt(self.buffer_scale);
        if (self.entered.items.len > 0) {
            var best: i32 = 1;
            for (self.entered.items) |name| if (self.plat.output(name)) |o| {
                best = @max(best, o.scale);
            };
            return @floatFromInt(best);
        }
        return if (self.guess > 0) self.guess else 1;
    }

    /// Report size, scale and pixel size when they change, and keep the
    /// surface's viewport (any scale) or buffer scale (integers) in step.
    /// Returns true when it reported a change.
    fn updateScale(self: *Window) bool {
        if (!self.configured) return false;
        return self.reportSize();
    }

    fn reportSize(self: *Window) bool {
        const logical = self.logical;
        const s = self.scale();
        if (logical.eql(self.reported.logical) and s == self.reported.scale) return false;
        if (self.viewport) |vp| {
            wl.call(vp, .set_destination, .{ int(logical.width), int(logical.height) });
        } else if (int(s) != self.applied_buffer_scale) {
            self.applied_buffer_scale = int(s);
            wl.call(self.surface, .set_buffer_scale, .{self.applied_buffer_scale});
        }
        self.reported.logical = logical;
        self.syncBlur();
        self.reported.scale = s;
        self.push(.{ .resized = .{
            .logical = logical,
            .pixels = .{ .width = @intFromFloat(@round(logical.width * s)), .height = @intFromFloat(@round(logical.height * s)) },
            .scale = s,
        } });
        for (self.plat.seats.items) |seat| if ((seat.focus == self or seat.frame_win == self) and (seat.cursor_shape == null or self.cursor_image != null)) seat.applyCursor();
        return true;
    }

    /// Keep the blurred area at the window's size. It takes effect with the
    /// next commit, together with the new size.
    fn syncBlur(self: *Window) void {
        if (self.background_effect == null and self.kde_blur == null) return;
        const radius: f32 = if (self.frame_mode == .normal) self.corner_radius else 0;
        const now: BlurShape = .{ int(self.logical.width), int(self.logical.height), int(radius) };
        if (std.meta.eql(self.blurred, now)) return;
        const region = wl.create(self.plat.g.compositor.?, .create_region, .{}) orelse return;
        defer wl.destroy(region, .destroy);
        self.blurred = now;
        var rows: RoundRows = .init(now[0], now[1], now[2]);
        while (rows.next()) |part| wl.call(region, .add, .{ part.x, part.y, part.width, part.height });
        if (self.background_effect) |effect| wl.call(effect, .set_blur_region, .{region});
        if (self.kde_blur) |blur| {
            wl.call(blur, .set_region, .{region});
            wl.call(blur, .commit, .{});
        }
    }

    fn startBlur(self: *Window) void {
        const g = &self.plat.g;
        if (g.background_effect) |m| {
            self.background_effect = wl.create(m, .get_background_effect, .{self.surface});
        } else if (g.kde_blur) |m| self.kde_blur = wl.create(m, .create, .{self.surface});
    }

    fn dropBlur(self: *Window) void {
        dropOpt(&self.background_effect);
        if (self.kde_blur) |blur| wl.destroy(blur, .release);
        self.kde_blur = null;
        self.blurred = .{ 0, 0, 0 };
    }

    pub fn setBlurBehind(self: *Window, on: bool) void {
        if (on == self.blur_behind) return;
        self.blur_behind = on;
        if (on) {
            self.startBlur();
            if (self.configured) self.syncBlur();
        } else {
            if (self.kde_blur != null) wl.call(self.plat.g.kde_blur.?, .unset, .{self.surface});
            self.dropBlur();
        }
        self.commitState();
    }

    pub fn blursBehind(self: *const Window) bool {
        if (self.background_effect != null) return self.plat.can_blur;
        return self.kde_blur != null;
    }

    /// Size or scale changed outside a configure.
    fn rescale(self: *Window) void {
        if (self.holding) return;
        if (self.updateScale()) self.syncFrame(false);
    }

    /// `decorations = true` tells the application to draw its own frame:
    /// it asked for none, or neither the compositor nor zer0 can draw one.
    fn reportDecorations(self: *Window) void {
        if (!self.configured) return;
        const client = self.decorations == .none or (!self.server_decorated and !self.canFrame());
        if (self.reported.decorations == client) return;
        self.reported.decorations = client;
        self.push(.{ .decorations = client });
    }

    // ---- zer0's frame --------------------------------------------------------

    fn canFrame(self: *const Window) bool {
        return !self.frame_failed and self.plat.g.subcompositor != null and self.plat.g.shm != null;
    }

    /// zer0 draws the frame: system decorations wanted, the compositor declines.
    fn framed(self: *const Window) bool {
        return self.decorations == .system and !self.server_decorated and self.canFrame();
    }

    fn frameLayout(self: *const Window) wf.Layout {
        return .{ .width = int(self.logical.width), .height = int(self.logical.height), .mode = self.frame_mode, .resizable = self.resizable };
    }

    fn frameInsets(self: *const Window) wf.Insets {
        return if (self.framed()) self.frameLayout().insets() else .{};
    }

    fn frameHit(self: *const Window, p: types.LogicalPoint) wf.Hit {
        return self.frameLayout().hit(p.x, p.y);
    }

    /// Create, update or remove the frame and keep the window geometry and
    /// size limits in step. With `look_only` nothing waits for the
    /// application's next frame, so the content surface is committed here.
    fn syncFrame(self: *Window, look_only: bool) void {
        if (!self.configured) return;
        const layout = self.frameLayout();
        var commit = false;
        if (self.framed() and self.frame == null) {
            const g = &self.plat.g;
            self.frame = wf.Frame.create(self.plat.gpa(), .{ .compositor = g.compositor.?, .subcompositor = g.subcompositor.?, .shm = g.shm.?, .viewporter = g.viewporter }, self.surface) catch blk: {
                self.frame_failed = true;
                self.reportDecorations();
                break :blk null;
            };
        } else if (!self.framed()) if (self.frame) |f| {
            for (self.plat.seats.items) |seat| seat.forgetFrame(self);
            f.destroy();
            self.frame = null;
            self.frame_hover = .none;
            self.frame_pressed = .none;
            commit = true;
        };
        if (self.frame) |f| commit = f.update(.{
            .layout = layout,
            .scale = self.scale(),
            .dark = self.plat.core.theme() == .dark,
            .focused = self.win.state.focused,
            .hover = self.frame_hover,
            .pressed = self.frame_pressed,
            .title = self.title[0..self.title_len],
        }) or commit;
        if (self.frame != null or self.geometry != null) {
            const geo: wf.Box = if (self.frame != null) layout.geometry() else .{ .w = layout.width, .h = layout.height };
            if (self.geometry == null or !std.meta.eql(self.geometry.?, geo)) {
                wl.call(self.xdg_surface.?, .set_window_geometry, .{ geo.x, geo.y, geo.w, geo.h });
                self.geometry = geo;
                commit = true;
            }
        }
        if (!self.frameInsets().eql(self.limit_insets)) {
            self.sendSizeLimits();
            commit = true;
        }
        if (commit and look_only) self.commitState();
    }

    /// Hover only changes pixels over the buttons.
    fn frameHover(self: *Window, hit: wf.Hit) void {
        const hover: wf.Hit = if (hit.isButton()) hit else .none;
        const pressed: wf.Hit = if (hit == .none) .none else self.frame_pressed;
        if (hover == self.frame_hover and pressed == self.frame_pressed) return;
        self.frame_hover = hover;
        self.frame_pressed = pressed;
        self.syncFrame(true);
    }

    fn framePress(self: *Window, seat: *Seat, hit: wf.Hit, clicks: u8) void {
        if (hit.isButton()) {
            self.frame_pressed = hit;
            return self.syncFrame(true);
        }
        if (hit == .caption) {
            if (clicks == 2 and self.resizable) {
                seat.clicks.reset();
                return self.toggleMaximized();
            }
            return self.request(.move, .{ seat.seat, self.plat.serial });
        }
        if (hit.edge()) |e| self.resizeWith(seat, e);
    }

    /// A button fires when released over the button it was pressed on.
    fn frameRelease(self: *Window, hit: wf.Hit) void {
        const pressed = self.frame_pressed;
        if (pressed == .none) return;
        self.frame_pressed = .none;
        self.syncFrame(true);
        if (hit == pressed) self.frameAction(hit);
    }

    fn frameAction(self: *Window, hit: wf.Hit) void {
        switch (hit) {
            .close => self.push(.close_requested),
            .maximize => self.toggleMaximized(),
            .minimize => self.setMode(.minimized),
            else => {},
        }
    }

    fn toggleMaximized(self: *Window) void {
        if (self.win.state.mode == .maximized) {
            self.request(.unset_maximized, .{});
        } else self.request(.set_maximized, .{});
    }

    fn onSurface(self: *Window, _: *wl.wl_surface.Object, ev: wl.wl_surface.Ev, a: [*]Arg) void {
        switch (ev) {
            .enter => if (self.plat.outputFor(a[0].o)) |o| {
                for (self.entered.items) |n| if (n == o.name) return;
                self.entered.append(self.plat.gpa(), o.name) catch return;
                self.displayChanged();
            },
            .leave => if (self.plat.outputFor(a[0].o)) |o| self.outputLeft(o.name),
            .preferred_buffer_scale => {
                self.buffer_scale = @max(1, a[0].i);
                self.rescale();
            },
            .preferred_buffer_transform => {},
        }
    }

    fn outputLeft(self: *Window, name: u32) void {
        for (self.entered.items, 0..) |n, i| if (n == name) {
            _ = self.entered.orderedRemove(i);
            self.displayChanged();
            return;
        };
    }

    /// Report the display the window is on. Between leaving one output and
    /// entering the next it stays on the last one.
    fn displayChanged(self: *Window) void {
        if (self.entered.items.len > 0) {
            const id = displayId(self.entered.items[0]);
            if (id != self.win.state.display) self.push(.{ .window_display = id });
        }
        self.rescale();
    }

    fn onFractional(self: *Window, _: *wl.wp_fractional_scale_v1.Object, _: wl.wp_fractional_scale_v1.Ev, a: [*]Arg) void {
        self.fractional_120 = @max(1, a[0].u);
        self.rescale();
    }

    /// The xdg_surface configure that follows applies the new mode.
    fn onDecoration(self: *Window, _: *wl.zxdg_toplevel_decoration_v1.Object, _: wl.zxdg_toplevel_decoration_v1.Ev, a: [*]Arg) void {
        self.server_decorated = a[0].u == 2;
    }

    fn requestDecorations(self: *Window) void {
        const d = self.decoration orelse return;
        wl.call(d, .set_mode, .{@as(u32, if (self.decorations == .system) 2 else 1)});
    }

    fn onFrame(self: *Window, cb: *wl.wl_callback.Object, _: wl.wl_callback.Ev, _: [*]Arg) void {
        wl.release(cb);
        self.frame_cb = null;
        self.push(.frame);
    }

    /// The callback rides on the next commit, which the swapchain's present makes.
    pub fn requestFrame(self: *Window) void {
        // What is drawn next goes with a commit of its own.
        self.drawn = self.configured;
        if (self.frame_cb != null) return;
        self.frame_cb = wl.create(self.surface, .frame, .{});
        if (self.frame_cb) |cb| wl.listen(cb, self, onFrame);
    }

    // ---- window operations ---------------------------------------------------

    pub fn setTitle(self: *Window, title: []const u8) void {
        var buf: [1024]u8 = undefined;
        self.request(.set_title, .{cstr(&buf, title)});
        self.title_len = cstr(&self.title, title).len;
        self.syncFrame(true);
    }

    /// Wayland clients size themselves only while floating; elsewhere the
    /// size is remembered for when the window floats again.
    pub fn setSize(self: *Window, size: types.LogicalSize) void {
        self.wanted = size;
        if (!self.configured or self.win.state.mode != .normal or self.pending.states & tiled_states != 0) return;
        self.logical = self.clamp(size);
        self.rescale();
    }

    /// Limits are window geometry, so they include zer0's frame; 0 stays
    /// "no limit".
    fn sendSizeLimits(self: *Window) void {
        const none: types.LogicalSize = .{ .width = 0, .height = 0 };
        const fixed: ?types.LogicalSize = if (self.resizable) null else self.logical;
        const min = fixed orelse self.min_size orelse none;
        const max = fixed orelse self.max_size orelse none;
        const ins = self.frameInsets();
        self.limit_insets = ins;
        const fx = ins.left + ins.right;
        const fy = ins.top + ins.bottom;
        const S = struct {
            fn grow(v: f32, by: i32) i32 {
                return if (int(v) > 0) int(v) + by else 0;
            }
        };
        self.request(.set_min_size, .{ S.grow(min.width, fx), S.grow(min.height, fy) });
        self.request(.set_max_size, .{ S.grow(max.width, fx), S.grow(max.height, fy) });
    }

    /// Size limits are double-buffered surface state; commit them now so they
    /// do not wait for the next frame.
    fn commitLimits(self: *Window) void {
        self.sendSizeLimits();
        self.commitState();
    }

    pub fn setMinSize(self: *Window, size: ?types.LogicalSize) void {
        self.min_size = size;
        self.commitLimits();
    }

    pub fn setMaxSize(self: *Window, size: ?types.LogicalSize) void {
        self.max_size = size;
        self.commitLimits();
    }

    pub fn setPosition(_: *Window, _: types.LogicalPoint) void {}

    pub fn setResizable(self: *Window, resizable: bool) void {
        self.resizable = resizable;
        self.commitLimits();
        self.syncFrame(true);
    }

    /// With a decoration manager the compositor answers with a configure,
    /// which applies the change; without one it applies now.
    pub fn setDecorations(self: *Window, decorations: types.Decorations) void {
        self.decorations = decorations;
        self.requestDecorations();
        if (self.decoration != null) return;
        self.syncFrame(true);
        self.reportDecorations();
    }

    pub fn setMode(self: *Window, mode: types.WindowMode) void {
        const t = self.toplevel orelse {
            self.start_mode = mode;
            return;
        };
        switch (mode) {
            .normal => {
                wl.call(t, .unset_fullscreen, .{});
                wl.call(t, .unset_maximized, .{});
            },
            .maximized => {
                if (self.win.state.mode == .fullscreen) wl.call(t, .unset_fullscreen, .{});
                wl.call(t, .set_maximized, .{});
            },
            .fullscreen => wl.call(t, .set_fullscreen, .{null}),
            .minimized => {
                wl.call(t, .set_minimized, .{});
                // xdg-shell never reports minimization; the next activation undoes it.
                if (self.win.state.mode != .minimized) self.push(.{ .mode = .minimized });
            },
        }
    }

    pub fn setVisible(self: *Window, visible: bool) void {
        if (visible) self.show() catch self.plat.markDead() else self.hide();
    }

    pub fn setAlwaysOnTop(_: *Window, _: bool) void {}

    pub fn setOpacity(_: *Window, _: f32) void {}

    pub fn setCursor(self: *Window, cursor: types.Cursor) void {
        if (self.cursor == cursor and self.cursor_image == null) return;
        self.cursor = cursor;
        self.dropCursorImage();
        self.refreshCursor();
    }

    pub fn setCursorImage(self: *Window, cursor: types.CursorImage) error{ OutOfMemory, Unsupported }!void {
        if (self.plat.g.shm == null) return error.Unsupported;
        var copy = cursor;
        copy.image = try cursor.image.dupe(self.plat.gpa());
        self.dropCursorImage();
        self.cursor_image = copy;
        self.refreshCursor();
    }

    fn dropCursorImage(self: *Window) void {
        if (self.cursor_buffer) |cc| wl.destroy(cc.buffer, .destroy);
        self.cursor_buffer = null;
        if (self.cursor_image) |c| c.image.deinit(self.plat.gpa());
        self.cursor_image = null;
    }

    /// Cursor surfaces use integer buffer scales.
    fn cursorScale(self: *const Window) u32 {
        return @intFromFloat(@max(1, @ceil(self.win.state.scale)));
    }

    /// The application's pointer image as a buffer for the current scale.
    fn customCursor(self: *Window) ?CachedCursor {
        const cursor = self.cursor_image orelse return null;
        const s = self.cursorScale();
        if (self.cursor_buffer) |cc| if (cc.scale == s) return cc;
        const a = self.plat.gpa();
        const r = cursor.render(a, @floatFromInt(s), s) catch return null;
        defer a.free(r.pixels);
        const buffer = self.plat.pixelBuffer(r.pixels, r.width, r.height) orelse return null;
        if (self.cursor_buffer) |cc| wl.destroy(cc.buffer, .destroy);
        self.cursor_buffer = .{ .cursor = .default, .scale = s, .buffer = buffer, .hot_x = r.hot_x / s, .hot_y = r.hot_y / s };
        return self.cursor_buffer;
    }

    /// Icons are square shared-memory buffers; other shapes are centred.
    pub fn setIcon(self: *Window, images: []const types.Image) error{OutOfMemory}!void {
        const m = self.plat.g.icons orelse return;
        self.dropIcon();
        if (images.len > 0) {
            const a = self.plat.gpa();
            const icon = wl.create(m, .create_icon, .{}) orelse return;
            self.icon = icon;
            errdefer self.dropIcon();
            for (images) |img| {
                const px = try img.premultiplied(a, img.width, img.height);
                defer a.free(px);
                const n = @max(img.width, img.height);
                const square = try a.alloc(u32, @as(usize, n) * n);
                defer a.free(square);
                @memset(square, 0);
                const x0 = (n - img.width) / 2;
                const y0 = (n - img.height) / 2;
                for (0..img.height) |y| @memcpy(square[(y + y0) * n + x0 ..][0..img.width], px[y * img.width ..][0..img.width]);
                const buffer = self.plat.pixelBuffer(square, n, n) orelse continue;
                self.icon_buffers.append(a, buffer) catch |err| {
                    wl.destroy(buffer, .destroy);
                    return err;
                };
                wl.call(icon, .add_buffer, .{ buffer, 1 });
            }
        }
        self.sendIcon();
        self.commitState();
    }

    fn sendIcon(self: *Window) void {
        const m = self.plat.g.icons orelse return;
        const t = self.toplevel orelse return;
        wl.call(m, .set_icon, .{ t, self.icon });
    }

    /// The buffers have to outlive the icon object.
    fn dropIcon(self: *Window) void {
        dropOpt(&self.icon);
        for (self.icon_buffers.items) |b| wl.destroy(b, .destroy);
        self.icon_buffers.clearAndFree(self.plat.gpa());
    }

    pub fn setCursorVisible(self: *Window, visible: bool) void {
        if (self.cursor_visible == visible) return;
        self.cursor_visible = visible;
        self.refreshCursor();
    }

    fn refreshCursor(self: *Window) void {
        for (self.plat.seats.items) |s| if (s.focus == self) s.applyCursor();
    }

    fn pointerSeat(self: *Window) ?*Seat {
        for (self.plat.seats.items) |s| if (s.pointer != null and s.focus == self) return s;
        for (self.plat.seats.items) |s| if (s.pointer != null) return s;
        return null;
    }

    pub fn setPointerLock(self: *Window, lock: types.PointerLock) bool {
        dropOpt(&self.locked);
        dropOpt(&self.confined);
        self.lock = .none;
        defer self.refreshCursor();
        if (lock == .none) return true;
        const c = self.plat.g.constraints orelse return false;
        const seat = self.pointerSeat() orelse return false;
        const ptr = seat.pointer.?;
        switch (lock) {
            .locked => self.locked = wl.create(c, .lock_pointer, .{ self.surface, ptr, null, 2 }),
            .confined => self.confined = wl.create(c, .confine_pointer, .{ self.surface, ptr, null, 2 }),
            .none => unreachable,
        }
        if (self.locked == null and self.confined == null) return false;
        self.lock = lock;
        return true;
    }

    /// Wayland moves the pointer only through pointer-warp-v1, or as a hint
    /// for where a locked pointer reappears.
    pub fn warpPointer(self: *Window, pos: types.LogicalPoint) void {
        if (self.locked) |l| wl.call(l, .set_cursor_position_hint, .{ pos.x, pos.y });
        const warp = self.plat.g.warp orelse return;
        const seat = self.pointerSeat() orelse return;
        if (seat.focus != self) return;
        wl.call(warp, .warp_pointer, .{ self.surface, seat.pointer.?, pos.x, pos.y, seat.enter_serial });
    }

    pub fn startMove(self: *Window) void {
        const seat = self.plat.activeSeat() orelse return;
        self.request(.move, .{ seat.seat, self.plat.serial });
    }

    pub fn startResize(self: *Window, edge: types.ResizeEdge) void {
        self.resizeWith(self.plat.activeSeat() orelse return, edge);
    }

    fn resizeWith(self: *Window, seat: *Seat, edge: types.ResizeEdge) void {
        const edges: u32 = switch (edge) {
            .top => 1,
            .bottom => 2,
            .left => 4,
            .top_left => 5,
            .bottom_left => 6,
            .right => 8,
            .top_right => 9,
            .bottom_right => 10,
        };
        self.request(.resize, .{ seat.seat, self.plat.serial, edges });
    }

    pub fn showWindowMenu(self: *Window, pos: types.LogicalPoint) void {
        const seat = self.plat.activeSeat() orelse return;
        self.request(.show_window_menu, .{ seat.seat, self.plat.serial, int(pos.x), int(pos.y) });
    }

    /// A token without an input serial cannot steal focus; compositors mark
    /// the window urgent instead, which is what attention means.
    pub fn requestAttention(self: *Window) void {
        self.requestToken(false);
    }

    pub fn activate(self: *Window) void {
        self.requestToken(true);
    }

    fn requestToken(self: *Window, with_serial: bool) void {
        if (self.token != null) return;
        const act = self.plat.g.activation orelse return;
        const tok = wl.create(act, .get_activation_token, .{}) orelse return;
        if (with_serial) if (self.plat.serial_seat) |s| wl.call(tok, .set_serial, .{ self.plat.serial, s.seat });
        wl.call(tok, .set_surface, .{self.surface});
        wl.call(tok, .commit, .{});
        wl.listen(tok, self, onToken);
        self.token = tok;
    }

    fn onToken(self: *Window, tok: *wl.xdg_activation_token_v1.Object, _: wl.xdg_activation_token_v1.Ev, a: [*]Arg) void {
        if (self.plat.g.activation) |act| if (a[0].s) |s| wl.call(act, .activate, .{ s, self.surface });
        wl.destroy(tok, .destroy);
        self.token = null;
    }

    /// Hand the launcher's startup-notification token to the compositor once,
    /// so the first window takes focus.
    fn useStartupToken(self: *Window) void {
        self.activate_on_map = false;
        const token = std.c.getenv("XDG_ACTIVATION_TOKEN") orelse return;
        if (self.plat.g.activation) |act| wl.call(act, .activate, .{ token, self.surface });
        _ = unsetenv("XDG_ACTIVATION_TOKEN");
    }

    pub fn setTextInput(self: *Window, state: ?types.TextInputState) void {
        if (state) |st| {
            self.surrounding.clearRetainingCapacity();
            self.surrounding.appendSlice(self.plat.gpa(), st.surrounding) catch {};
            var copy = st;
            copy.surrounding = self.surrounding.items;
            self.text_input = copy;
        } else self.text_input = null;
        for (self.plat.seats.items) |s| if (s.ti_focus == self) s.sendTextInput(self.text_input);
    }

    pub fn startDrag(self: *Window, options: types.DragOptions, data: *Payload) error{ OutOfMemory, DragRefused }!void {
        const plat = self.plat;
        const m = plat.g.data_devices orelse return error.DragRefused;
        const seat = plat.activeSeat() orelse return error.DragRefused;
        const dev = seat.data_device orelse return error.DragRefused;
        plat.endDrag(.none);
        var image: ?types.CursorImage.Rendered = null;
        const scale_int = self.cursorScale();
        if (options.image) |img| image = try img.render(plat.gpa(), @floatFromInt(scale_int), scale_int);
        defer if (image) |r| plat.gpa().free(r.pixels);
        const source = wl.create(m, .create_data_source, .{}) orelse return error.DragRefused;
        plat.offerAll(source, data);
        // The protocol has no link action.
        if (wl.version(source) >= 3) wl.call(source, .set_actions, .{@as(u32, @intFromBool(options.actions.copy)) | @as(u32, @intFromBool(options.actions.move)) << 1});
        plat.drag = .{ .window = self.win.id, .payload = data.*, .source = source };
        const d = &plat.drag.?;
        if (image) |r| {
            d.icon_buffer = plat.pixelBuffer(r.pixels, r.width, r.height);
            if (d.icon_buffer != null) d.icon = wl.create(plat.g.compositor.?, .create_surface, .{});
        }
        wl.call(dev, .start_drag, .{ source, self.surface, d.icon, plat.serial });
        if (d.icon) |surf| {
            const r = image.?;
            const dx = -@as(i32, @intCast(r.hot_x / scale_int));
            const dy = -@as(i32, @intCast(r.hot_y / scale_int));
            const old = wl.version(surf) < 5;
            wl.call(surf, .set_buffer_scale, .{scale_int});
            wl.call(surf, .attach, .{ d.icon_buffer, if (old) dx else 0, if (old) dy else 0 });
            if (!old) wl.call(surf, .offset, .{ dx, dy });
            wl.call(surf, .damage, .{ 0, 0, std.math.maxInt(i32), std.math.maxInt(i32) });
            wl.call(surf, .commit, .{});
        }
        _ = wl.c.wl_display_flush(plat.display);
    }

    pub fn setDropAction(self: *Window, action: types.DragAction) void {
        for (self.plat.seats.items) |s| if (s.dnd.win == self) s.answerDrag(action);
    }

    pub fn setParent(self: *Window, parent: ?*os.Window) void {
        self.parent = if (parent) |pw| switch (pw.impl) {
            .wayland => |w| w,
            else => null,
        } else null;
        self.sendParent();
    }

    fn sendParent(self: *Window) void {
        self.request(.set_parent, .{if (self.parent) |p| p.toplevel else null});
    }

    fn onExported(self: *Window, _: *wl.zxdg_exported_v2.Object, ev: wl.zxdg_exported_v2.Ev, a: [*]Arg) void {
        if (ev != .handle) return;
        const h = wl.str(a[0]);
        // A handle that does not fit would be useless cut short.
        self.export_len = if (h.len <= self.export_handle.len) h.len else 0;
        @memcpy(self.export_handle[0..self.export_len], h[0..self.export_len]);
    }

    /// `wayland:` and the xdg-foreign handle, once the compositor sent it.
    /// Wayland never tells a client where its window is.
    pub fn screenOrigin(_: *Window) ?types.LogicalPoint {
        return null;
    }

    pub fn exportHandle(self: *Window, buf: []u8) []const u8 {
        if (self.export_len == 0) return "";
        return std.fmt.bufPrint(buf, "wayland:{s}", .{self.export_handle[0..self.export_len]}) catch "";
    }

    /// idle-inhibit-unstable-v1: the compositor stays awake while the
    /// surface is visible, which is what an inhibiting window means.
    pub fn setIdleInhibit(self: *Window, on: bool) types.IdleInhibit {
        if (!on) {
            dropOpt(&self.idle_inhibitor);
            _ = wl.c.wl_display_flush(self.plat.display);
            return .unavailable;
        }
        const m = self.plat.g.idle_inhibit orelse return .unavailable;
        if (self.idle_inhibitor == null) self.idle_inhibitor = wl.create(m, .create_inhibitor, .{self.surface});
        _ = wl.c.wl_display_flush(self.plat.display);
        return if (self.idle_inhibitor != null) .full else .unavailable;
    }

    /// Activate with a token from elsewhere (xdg-activation).
    pub fn activateWith(self: *Window, token: []const u8) void {
        const act = self.plat.g.activation orelse return;
        var buf: [512]u8 = undefined;
        wl.call(act, .activate, .{ cstr(&buf, token), self.surface });
        _ = wl.c.wl_display_flush(self.plat.display);
    }
};

test {
    _ = wl;
    _ = xcursor;
    _ = wf;
}

test "cursor shapes follow the protocol order" {
    try std.testing.expectEqual(@as(u32, 1), shapeOf(.default));
    try std.testing.expectEqual(@as(u32, 4), shapeOf(.pointer));
    try std.testing.expectEqual(@as(u32, 29), shapeOf(.nwse_resize));
    try std.testing.expectEqual(@as(u32, 34), shapeOf(.zoom_out));
}

test "C strings are cut on UTF-8 boundaries" {
    var buf: [5]u8 = undefined;
    try std.testing.expectEqualStrings("abé", cstr(&buf, "abéé"));
    try std.testing.expectEqualStrings("ab", cstr(buf[0..4], "abéé"));
    try std.testing.expectEqualStrings("abcd", cstr(&buf, "abcdef"));
}
