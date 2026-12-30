//! The XDND v5 drag source: a pointer grab that follows the pointer, tells
//! the window under it about the drag, and hands the data over through the
//! XdndSelection, which `x11_clip.zig` serves like any other selection.
const std = @import("std");
const types = @import("../types.zig");
const Payload = @import("../payload.zig").Payload;
const sys = @import("sys.zig");
const abi = @import("x11_abi.zig");
const clip = @import("x11_clip.zig");
const x11 = @import("x11.zig");

const Atom = abi.Atom;
const XWindow = abi.Window;
/// How long a target may take to answer a position, and to take the data.
const status_timeout_ns = 2 * std.time.ns_per_s;
const finish_timeout_ns = 60 * std.time.ns_per_s;

pub const Source = struct {
    window: types.WindowId,
    actions: types.DragActions,
    /// The window under the pointer that takes part, and where its messages
    /// go (itself or its XdndProxy).
    target: XWindow = 0,
    dest: XWindow = 0,
    version: c_long = 0,
    accepted: bool = false,
    action: types.DragAction = .none,
    /// A position was sent and not answered; the newest one waits its turn.
    waiting: bool = false,
    stale: bool = false,
    root: [2]c_int,
    state: c_uint = 0,
    released: bool = false,
    dropped: bool = false,
    deadline: ?u64 = null,
    /// The application's drag image as a cursor.
    image: abi.Cursor = 0,
};

/// Takes `data` over on success.
pub fn start(p: *x11.Platform, w: *x11.Window, options: types.DragOptions, data: *Payload) !void {
    if (p.drag != null) finish(p, .none);
    var image: abi.Cursor = 0;
    if (options.image) |img| image = p.makeCursor(img) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.Unsupported => 0,
    };
    errdefer if (image != 0) {
        _ = p.x.XFreeCursor(p.dpy, image);
    };
    // The button press that starts the drag holds a grab of its own.
    if (p.xi) |xi| _ = xi.XIUngrabDevice(p.dpy, p.last_device, abi.CurrentTime);
    _ = p.x.XUngrabPointer(p.dpy, abi.CurrentTime);
    const mask: c_uint = @intCast(abi.ButtonReleaseMask | abi.PointerMotionMask);
    const cursor = if (image != 0) image else p.loadCursor(.grabbing);
    if (p.x.XGrabPointer(p.dpy, w.xwin, 0, mask, abi.GrabModeAsync, abi.GrabModeAsync, abi.None, cursor, abi.CurrentTime) != abi.GrabSuccess) return error.DragRefused;
    errdefer _ = p.x.XUngrabPointer(p.dpy, abi.CurrentTime);
    try clip.offerDrag(p, data);
    p.drag = .{ .window = w.win.id, .actions = options.actions, .root = p.last_root, .image = image };
    p.core.push(.{ .window = w.win.id, .data = .pointer_leave });
    move(p, p.last_root, 0);
}

/// Pointer and key events while dragging. True when the event was the drag's.
pub fn onEvent(p: *x11.Platform, ev: *const abi.XEvent) bool {
    const d = &(p.drag orelse return false);
    switch (ev.type) {
        abi.MotionNotify => {
            p.last_time = ev.input.time;
            p.last_root = .{ ev.input.x_root, ev.input.y_root };
            if (!d.released) move(p, p.last_root, ev.input.state);
            return true;
        },
        abi.ButtonRelease => {
            if (ev.input.detail > 3) return true;
            p.last_time = ev.input.time;
            if (!d.released) release(p);
            return true;
        },
        abi.ClientMessage => {
            const c = &ev.client;
            if (c.window != p.helper) return false;
            if (c.message_type == p.atoms.XdndStatus) onStatus(p, c) else if (c.message_type == p.atoms.XdndFinished) onFinished(p, c) else return false;
            return true;
        },
        else => return false,
    }
}

pub fn cancel(p: *x11.Platform) void {
    if (p.drag != null) finish(p, .none);
}

fn move(p: *x11.Platform, root: [2]c_int, state: c_uint) void {
    const d = &p.drag.?;
    d.root = root;
    d.state = state;
    const t = findTarget(p, root);
    if (t.window != d.target) {
        leave(p);
        d.target = t.window;
        d.dest = t.dest;
        d.version = @min(5, t.version);
        d.accepted = false;
        d.waiting = false;
        if (d.target != 0) enter(p);
        showCursor(p);
    }
    if (d.target != 0) position(p);
}

const Target = struct { window: XWindow = 0, dest: XWindow = 0, version: c_long = 0 };

/// The topmost window under the pointer that speaks XDND.
fn findTarget(p: *x11.Platform, root: [2]c_int) Target {
    var win = p.root;
    var depth: usize = 0;
    while (depth < 32) : (depth += 1) {
        var x: c_int = 0;
        var y: c_int = 0;
        var child: XWindow = 0;
        if (p.x.XTranslateCoordinates(p.dpy, p.root, win, root[0], root[1], &x, &y, &child) == 0 or child == 0) return .{};
        win = child;
        var dest = win;
        if (longProp(p, win, p.atoms.XdndProxy, abi.XA.WINDOW)) |proxy| {
            // A proxy names itself, or it is left over from a dead client.
            if (longProp(p, proxy, p.atoms.XdndProxy, abi.XA.WINDOW) == proxy) dest = proxy;
        }
        if (longProp(p, dest, p.atoms.XdndAware, abi.XA.ATOM)) |version| {
            return .{ .window = win, .dest = dest, .version = @intCast(@min(version, 255)) };
        }
    }
    return .{};
}

fn longProp(p: *x11.Platform, win: XWindow, name: Atom, prop_type: Atom) ?c_ulong {
    const prop = p.getProp(win, name, prop_type, false) orelse return null;
    defer prop.deinit(p);
    const v = prop.longs();
    return if (v.len > 0) v[0] else null;
}

fn send(p: *x11.Platform, message: Atom, l: [4]c_long) void {
    const d = &p.drag.?;
    var ev: abi.XEvent = .{ .client = .{
        .h = .{ .type = abi.ClientMessage, .serial = 0, .send_event = 1, .display = p.dpy },
        .window = d.target,
        .message_type = message,
        .format = 32,
        .l = .{ @bitCast(p.helper), l[0], l[1], l[2], l[3] },
    } };
    _ = p.x.XSendEvent(p.dpy, d.dest, 0, 0, &ev);
}

fn enter(p: *x11.Platform) void {
    const atoms = p.sel.owned[2].atoms.items;
    var l: [4]c_long = @splat(0);
    l[0] = p.drag.?.version << 24 | @as(c_long, if (atoms.len > 3) 1 else 0);
    for (atoms[0..@min(3, atoms.len)], l[1..][0..@min(3, atoms.len)]) |a, *dst| dst.* = @bitCast(a);
    send(p, p.atoms.XdndEnter, l);
}

fn leave(p: *x11.Platform) void {
    if (p.drag.?.target != 0) send(p, p.atoms.XdndLeave, @splat(0));
}

/// One position at a time is in flight; the answer sends the newest.
fn position(p: *x11.Platform) void {
    const d = &p.drag.?;
    if (d.waiting) {
        d.stale = true;
        return;
    }
    d.waiting = true;
    d.stale = false;
    const xy = (@as(c_long, d.root[0]) & 0xffff) << 16 | (@as(c_long, d.root[1]) & 0xffff);
    send(p, p.atoms.XdndPosition, .{ 0, xy, @bitCast(p.last_time), @bitCast(clip.actionAtom(p, wanted(d))) });
}

/// Shift moves, Ctrl copies, both link, as everywhere else; without them the
/// first action the application allows.
fn wanted(d: *const Source) types.DragAction {
    const shift = d.state & abi.ShiftMask != 0;
    const ctrl = d.state & abi.ControlMask != 0;
    if (shift and ctrl and d.actions.link) return .link;
    if (shift and !ctrl and d.actions.move) return .move;
    if (ctrl and !shift and d.actions.copy) return .copy;
    return d.actions.first();
}

fn onStatus(p: *x11.Platform, c: *const abi.ClientMessageEvent) void {
    const d = &p.drag.?;
    if (@as(XWindow, @bitCast(c.l[0])) != d.target or d.dropped) return;
    d.waiting = false;
    const action: types.DragAction = if (c.l[1] & 1 != 0) clip.atomAction(p, @bitCast(c.l[4])) else .none;
    d.action = action;
    d.accepted = action != .none;
    showCursor(p);
    if (d.released) return drop(p);
    if (d.stale) position(p);
}

fn release(p: *x11.Platform) void {
    const d = &p.drag.?;
    d.released = true;
    _ = p.x.XUngrabPointer(p.dpy, abi.CurrentTime);
    if (d.waiting) {
        d.deadline = sys.nowNs() + status_timeout_ns;
        return;
    }
    drop(p);
}

fn drop(p: *x11.Platform) void {
    const d = &p.drag.?;
    if (d.target == 0 or !d.accepted) return finish(p, .none);
    d.dropped = true;
    d.deadline = sys.nowNs() + finish_timeout_ns;
    send(p, p.atoms.XdndDrop, .{ 0, @bitCast(p.last_time), 0, 0 });
}

fn onFinished(p: *x11.Platform, c: *const abi.ClientMessageEvent) void {
    const d = &p.drag.?;
    if (!d.dropped or @as(XWindow, @bitCast(c.l[0])) != d.target) return;
    // Before version 5 a finished drop carries no result.
    const ok = d.version < 5 or c.l[1] & 1 != 0;
    const action = if (d.version >= 5) clip.atomAction(p, @bitCast(c.l[2])) else d.action;
    finish(p, if (ok) action else .none);
}

pub fn expire(p: *x11.Platform, now: u64) void {
    const d = p.drag orelse return;
    if (now >= d.deadline orelse return) finish(p, .none);
}

fn finish(p: *x11.Platform, action: types.DragAction) void {
    const d = p.drag.?;
    if (!d.dropped) leave(p);
    if (!d.released) _ = p.x.XUngrabPointer(p.dpy, abi.CurrentTime);
    if (d.image != 0) _ = p.x.XFreeCursor(p.dpy, d.image);
    p.drag = null;
    clip.endDrag(p);
    p.core.push(.{ .window = d.window, .data = .{ .drag_finished = action } });
}

fn showCursor(p: *x11.Platform) void {
    const d = &p.drag.?;
    if (d.released) return;
    const undecided = d.target == 0 or (d.waiting and !d.accepted);
    const shape: types.Cursor = if (undecided) .grabbing else if (!d.accepted) .no_drop else switch (d.action) {
        .copy => .copy,
        .link => .alias,
        .move, .none => .grabbing,
    };
    const cursor = if (d.image != 0 and shape != .no_drop) d.image else p.loadCursor(shape);
    _ = p.x.XChangeActivePointerGrab(p.dpy, @intCast(abi.ButtonReleaseMask | abi.PointerMotionMask), cursor, abi.CurrentTime);
}
