//! X11 selections: owning CLIPBOARD and PRIMARY (TARGETS, TIMESTAMP,
//! MULTIPLE, INCR for large payloads), reading them through a hidden helper
//! window (INCR, STRING fallback, 2 s inactivity timeout), and the XDND v5
//! drop target, whose data arrives through the same reader.
const std = @import("std");
const types = @import("../types.zig");
const os = @import("../root.zig");
const Payload = @import("../payload.zig").Payload;
const sys = @import("sys.zig");
const abi = @import("x11_abi.zig");
const uris = @import("uri_list.zig");
const x11 = @import("x11.zig");

const Atom = abi.Atom;
const XWindow = abi.Window;
const timeout_ns = 2 * std.time.ns_per_s;

/// Selection slots: the two clipboard targets and the XDND selection.
pub const Slot = enum(u2) { clipboard, primary, dnd };

/// A selection we own. `atoms[i]` names `payload.mimes[i]`.
const Owned = struct {
    payload: ?Payload = null,
    atoms: std.ArrayList(Atom) = .empty,
    time: abi.Time = 0,

    fn clear(o: *Owned) void {
        if (o.payload) |*held| held.deinit();
        o.payload = null;
        o.atoms.clearRetainingCapacity();
    }

    fn take(o: *Owned, p: *x11.Platform, data: *Payload) !void {
        try o.atoms.ensureTotalCapacity(p.alloc, data.mimes.items.len);
        o.clear();
        for (data.mimes.items) |m| o.atoms.appendAssumeCapacity(p.intern(m));
        o.payload = data.*;
        o.time = p.last_time;
    }

    fn byAtom(o: *Owned, atom: Atom) ?[]const u8 {
        const i = std.mem.indexOfScalar(Atom, o.atoms.items, atom) orelse return null;
        return o.payload.?.bytes(i);
    }
};

const Read = struct {
    slot: Slot,
    kind: union(enum) { user: u32, targets, drop },
    mime: []const u8 = "",
    target: Atom,
    fallback: bool = false,
    started: bool = false,
    incr: bool = false,
    deadline: u64 = 0,
    data: std.ArrayList(u8) = .empty,
};

/// An outgoing INCR transfer to another client.
const Send = struct { requestor: XWindow, property: Atom, type: Atom, bytes: []u8, offset: usize = 0, deadline: u64 };

/// A drag from another client over one of our windows.
const Drag = struct {
    /// The offered types and their atoms.
    mimes: std.ArrayList([]const u8) = .empty,
    source: XWindow = 0,
    window: types.WindowId = .none,
    xwin: XWindow = 0,
    version: c_long = 0,
    type: Atom = 0,
    time: abi.Time = 0,
    x: f32 = 0,
    y: f32 = 0,
    entered: bool = false,

    fn clear(d: *Drag, a: std.mem.Allocator) void {
        freeNames(a, &d.mimes);
        d.* = .{ .mimes = d.mimes };
    }
};

pub const Selections = struct {
    /// Indexed by `Slot`; the last one is our own drag.
    owned: [3]Owned = .{ .{}, .{}, .{} },
    /// TARGETS of the current foreign owner, as MIME names.
    foreign: [2]std.ArrayList([]const u8) = .{ .empty, .empty },
    reads: std.ArrayList(Read) = .empty,
    sends: std.ArrayList(Send) = .empty,
    drag: Drag = .{},
    /// Largest property write; bigger payloads go out with INCR.
    chunk: usize = 64 * 1024,

    pub fn deinit(self: *Selections, a: std.mem.Allocator) void {
        for (&self.owned) |*o| {
            o.clear();
            o.atoms.deinit(a);
        }
        self.drag.clear(a);
        self.drag.mimes.deinit(a);
        for (&self.foreign) |*f| {
            freeNames(a, f);
            f.deinit(a);
        }
        for (self.reads.items) |*r| freeRead(a, r);
        self.reads.deinit(a);
        for (self.sends.items) |s| a.free(s.bytes);
        self.sends.deinit(a);
    }

    pub fn nextDeadline(self: *const Selections) ?u64 {
        var d: ?u64 = null;
        for (self.reads.items) |r| if (r.started) {
            d = @min(d orelse r.deadline, r.deadline);
        };
        for (self.sends.items) |s| d = @min(d orelse s.deadline, s.deadline);
        return d;
    }
};

fn freeNames(a: std.mem.Allocator, list: *std.ArrayList([]const u8)) void {
    for (list.items) |m| a.free(m);
    list.clearRetainingCapacity();
}

fn freeRead(a: std.mem.Allocator, r: *Read) void {
    a.free(r.mime);
    r.data.deinit(a);
}

fn selAtom(p: *const x11.Platform, slot: Slot) Atom {
    return switch (slot) {
        .clipboard => p.atoms.CLIPBOARD,
        .primary => abi.XA.PRIMARY,
        .dnd => p.atoms.XdndSelection,
    };
}

fn propAtom(p: *const x11.Platform, slot: Slot) Atom {
    return switch (slot) {
        .clipboard => p.atoms.ZER0_CLIPBOARD,
        .primary => p.atoms.ZER0_PRIMARY,
        .dnd => p.atoms.ZER0_XDND,
    };
}

fn slotFor(target: types.ClipboardTarget) Slot {
    return if (target == .primary) .primary else .clipboard;
}

fn slotOf(p: *const x11.Platform, selection: Atom) ?Slot {
    if (selection == p.atoms.CLIPBOARD) return .clipboard;
    if (selection == abi.XA.PRIMARY) return .primary;
    if (selection == p.atoms.XdndSelection) return .dnd;
    return null;
}

/// The atom to request for a MIME type: X11 spells UTF-8 text UTF8_STRING.
fn readAtom(p: *x11.Platform, mime: []const u8) Atom {
    if (std.mem.eql(u8, mime, types.text_mime)) return p.atoms.UTF8_STRING;
    return p.intern(mime);
}

// ---- owning ----------------------------------------------------------------

/// Takes `data` over on success.
pub fn set(p: *x11.Platform, target: types.ClipboardTarget, data: *Payload) !void {
    const sel = selAtom(p, slotFor(target));
    _ = p.x.XSetSelectionOwner(p.dpy, sel, p.helper, p.last_time);
    if (p.x.XGetSelectionOwner(p.dpy, sel) != p.helper) return error.ClipboardRefused;
    try p.sel.owned[@backingInt(target)].take(p, data);
}

/// Own the drag selection and list its types. Takes `data` over on success.
pub fn offerDrag(p: *x11.Platform, data: *Payload) !void {
    _ = p.x.XSetSelectionOwner(p.dpy, p.atoms.XdndSelection, p.helper, p.last_time);
    if (p.x.XGetSelectionOwner(p.dpy, p.atoms.XdndSelection) != p.helper) return error.DragRefused;
    const o = &p.sel.owned[@backingInt(Slot.dnd)];
    try o.take(p, data);
    p.setProp32(p.helper, p.atoms.XdndTypeList, abi.XA.ATOM, o.atoms.items);
}

pub fn endDrag(p: *x11.Platform) void {
    p.sel.owned[@backingInt(Slot.dnd)].clear();
    _ = p.x.XDeleteProperty(p.dpy, p.helper, p.atoms.XdndTypeList);
}

pub fn onRequest(p: *x11.Platform, req: *const abi.SelectionRequestEvent) void {
    var reply: abi.XEvent = .{ .selection = .{
        .h = .{ .type = abi.SelectionNotify, .serial = 0, .send_event = 1, .display = p.dpy },
        .requestor = req.requestor,
        .selection = req.selection,
        .target = req.target,
        .property = abi.None,
        .time = req.time,
    } };
    const slot = slotOf(p, req.selection) orelse return;
    const o = &p.sel.owned[@backingInt(slot)];
    if (o.payload != null and (req.time == abi.CurrentTime or req.time >= o.time)) {
        const prop = if (req.property == abi.None) req.target else req.property;
        if (serve(p, o, req.requestor, req.target, prop, true)) reply.selection.property = prop;
    }
    _ = p.x.XSendEvent(p.dpy, req.requestor, 0, 0, &reply);
}

fn serve(p: *x11.Platform, o: *Owned, requestor: XWindow, target: Atom, prop: Atom, allow_multiple: bool) bool {
    const at = &p.atoms;
    if (target == at.TARGETS) {
        var list: std.ArrayList(c_ulong) = .empty;
        defer list.deinit(p.alloc);
        list.appendSlice(p.alloc, &.{ at.TARGETS, at.TIMESTAMP, at.MULTIPLE }) catch return false;
        list.appendSlice(p.alloc, o.atoms.items) catch return false;
        p.setProp32(requestor, prop, abi.XA.ATOM, list.items);
    } else if (target == at.TIMESTAMP) {
        p.setProp32(requestor, prop, abi.XA.INTEGER, &.{o.time});
    } else if (target == at.MULTIPLE) {
        if (!allow_multiple) return false;
        const pairs = p.getProp(requestor, prop, abi.AnyPropertyType, false) orelse return false;
        defer pairs.deinit(p);
        const v: []c_ulong = @constCast(pairs.longs());
        var i: usize = 0;
        while (i + 1 < v.len) : (i += 2) {
            if (v[i + 1] == abi.None or !serve(p, o, requestor, v[i], v[i + 1], false)) v[i + 1] = abi.None;
        }
        p.setProp32(requestor, prop, at.ATOM_PAIR, v);
    } else {
        const bytes = o.byAtom(target) orelse return false;
        if (bytes.len <= p.sel.chunk) {
            p.setProp8(requestor, prop, target, bytes);
            return true;
        }
        const copy = p.alloc.dupe(u8, bytes) catch return false;
        p.sel.sends.append(p.alloc, .{ .requestor = requestor, .property = prop, .type = target, .bytes = copy, .deadline = sys.nowNs() + 5 * timeout_ns }) catch {
            p.alloc.free(copy);
            return false;
        };
        _ = p.x.XSelectInput(p.dpy, requestor, abi.PropertyChangeMask);
        p.setProp32(requestor, prop, at.INCR, &.{bytes.len});
    }
    return true;
}

/// PropertyNotify on another client's window: the next INCR chunk is due.
pub fn onRequestorProperty(p: *x11.Platform, ev: *const abi.PropertyEvent) void {
    if (ev.state != abi.PropertyDelete) return;
    for (p.sel.sends.items, 0..) |*s, i| {
        if (s.requestor != ev.window or s.property != ev.atom) continue;
        const n = @min(p.sel.chunk, s.bytes.len - s.offset);
        p.setProp8(s.requestor, s.property, s.type, s.bytes[s.offset..][0..n]);
        s.offset += n;
        s.deadline = sys.nowNs() + 5 * timeout_ns;
        if (n == 0) {
            _ = p.x.XSelectInput(p.dpy, s.requestor, 0);
            p.alloc.free(s.bytes);
            _ = p.sel.sends.swapRemove(i);
        }
        return;
    }
}

pub fn onClear(p: *x11.Platform, selection: Atom) void {
    const slot = slotOf(p, selection) orelse return;
    if (slot == .dnd) return;
    p.sel.owned[@backingInt(slot)].clear();
    if (p.fixes == null) changed(p, slot);
}

/// XFixes: some client took a selection.
pub fn onOwnerChange(p: *x11.Platform, ev: *const abi.XFixesSelectionEvent) void {
    const slot = slotOf(p, ev.selection) orelse return;
    if (slot == .dnd or ev.owner == p.helper) return;
    p.sel.owned[@backingInt(slot)].clear();
    changed(p, slot);
}

fn changed(p: *x11.Platform, slot: Slot) void {
    freeNames(p.alloc, &p.sel.foreign[@backingInt(slot)]);
    p.core.push(.{ .data = .{ .clipboard_changed = if (slot == .primary) .primary else .clipboard } });
    probe(p, slot);
}

/// Ask the current owner for its TARGETS so `clipboardMimes` can answer.
pub fn probe(p: *x11.Platform, slot: Slot) void {
    for (p.sel.reads.items) |r| if (r.slot == slot and r.kind == .targets and !r.started) return;
    if (p.x.XGetSelectionOwner(p.dpy, selAtom(p, slot)) == abi.None) return;
    p.sel.reads.append(p.alloc, .{ .slot = slot, .kind = .targets, .target = p.atoms.TARGETS }) catch return;
    startNext(p, slot);
}

pub fn mimes(p: *x11.Platform, target: types.ClipboardTarget) []const []const u8 {
    const i = @backingInt(target);
    if (p.sel.owned[i].payload) |*held| return held.mimes.items;
    return p.sel.foreign[i].items;
}

// ---- reading ---------------------------------------------------------------

pub fn read(p: *x11.Platform, target: types.ClipboardTarget, mime: []const u8, request: u32) void {
    const o = &p.sel.owned[@backingInt(target)];
    if (o.payload) |*held| return answer(p, target, mime, request, held.get(mime));
    const slot = slotFor(target);
    if (p.x.XGetSelectionOwner(p.dpy, selAtom(p, slot)) == abi.None) return answer(p, target, mime, request, null);
    const m = p.alloc.dupe(u8, mime) catch return answer(p, target, mime, request, null);
    p.sel.reads.append(p.alloc, .{ .slot = slot, .kind = .{ .user = request }, .mime = m, .target = readAtom(p, mime) }) catch {
        p.alloc.free(m);
        return answer(p, target, mime, request, null);
    };
    // A MIME-list probe in flight must not hold up the caller's 2 s budget:
    // restart it after this read. Its late reply is told apart by target.
    if (active(p, slot)) |i| if (p.sel.reads.items[i].kind == .targets) {
        var r = p.sel.reads.orderedRemove(i);
        freeRead(p.alloc, &r);
        probe(p, slot);
    };
    startNext(p, slot);
}

fn answer(p: *x11.Platform, target: types.ClipboardTarget, mime: []const u8, request: u32, bytes: ?[]const u8) void {
    const q = &p.core.events;
    p.core.push(.{ .data = .{ .clipboard_data = .{
        .request = request,
        .target = target,
        .mime = q.dupe(mime) orelse "",
        .bytes = if (bytes) |b| q.dupe(b) else null,
    } } });
}

fn startNext(p: *x11.Platform, slot: Slot) void {
    for (p.sel.reads.items) |r| if (r.slot == slot and r.started) return;
    for (p.sel.reads.items) |*r| if (r.slot == slot) {
        r.started = true;
        r.deadline = sys.nowNs() + timeout_ns;
        const time = if (slot == .dnd) p.sel.drag.time else abi.CurrentTime;
        _ = p.x.XConvertSelection(p.dpy, selAtom(p, slot), r.target, propAtom(p, slot), p.helper, time);
        return;
    };
}

fn active(p: *x11.Platform, slot: Slot) ?usize {
    for (p.sel.reads.items, 0..) |r, i| if (r.slot == slot and r.started) return i;
    return null;
}

/// SelectionNotify on the helper window: a conversion finished or failed.
pub fn onNotify(p: *x11.Platform, ev: *const abi.SelectionEvent) void {
    const slot = slotOf(p, ev.selection) orelse return;
    const i = active(p, slot) orelse return;
    const r = &p.sel.reads.items[i];
    if (ev.target != r.target) return;
    if (ev.property == abi.None) return fail(p, i);
    const prop = p.getProp(p.helper, propAtom(p, slot), abi.AnyPropertyType, true) orelse return fail(p, i);
    defer prop.deinit(p);
    if (prop.type == p.atoms.INCR) {
        r.incr = true;
        r.deadline = sys.nowNs() + timeout_ns;
        return;
    }
    r.data.appendSlice(p.alloc, prop.bytes()) catch return fail(p, i);
    finish(p, i, prop.type);
}

/// PropertyNotify on the helper window: the next incoming INCR chunk.
pub fn onHelperProperty(p: *x11.Platform, ev: *const abi.PropertyEvent) void {
    if (ev.state != abi.PropertyNewValue) return;
    inline for (.{ Slot.clipboard, Slot.primary, Slot.dnd }) |slot| if (ev.atom == propAtom(p, slot)) {
        const i = active(p, slot) orelse return;
        const r = &p.sel.reads.items[i];
        if (!r.incr) return;
        const prop = p.getProp(p.helper, ev.atom, abi.AnyPropertyType, true) orelse return fail(p, i);
        defer prop.deinit(p);
        if (prop.bytes().len == 0) return finish(p, i, prop.type);
        r.data.appendSlice(p.alloc, prop.bytes()) catch return fail(p, i);
        r.deadline = sys.nowNs() + timeout_ns;
        return;
    };
}

fn fail(p: *x11.Platform, i: usize) void {
    const r = &p.sel.reads.items[i];
    // Text the owner will not give as UTF8_STRING may still come as STRING.
    if (r.kind == .user and !r.fallback and os.isTextMime(r.mime) and r.target != abi.XA.STRING) {
        r.fallback = true;
        r.target = abi.XA.STRING;
        r.started = false;
        r.incr = false;
        r.data.clearRetainingCapacity();
        return startNext(p, r.slot);
    }
    r.data.clearRetainingCapacity();
    complete(p, i, false, 0);
}

fn finish(p: *x11.Platform, i: usize, type_atom: Atom) void {
    complete(p, i, true, type_atom);
}

fn complete(p: *x11.Platform, i: usize, ok: bool, type_atom: Atom) void {
    var r = p.sel.reads.orderedRemove(i);
    defer freeRead(p.alloc, &r);
    const target: types.ClipboardTarget = if (r.slot == .primary) .primary else .clipboard;
    switch (r.kind) {
        .user => |req| {
            if (!ok) return answer(p, target, r.mime, req, null);
            if (type_atom == abi.XA.STRING and os.isTextMime(r.mime)) {
                const utf8 = latin1ToUtf8(p.core.events.payloadAllocator(), r.data.items) catch null;
                p.core.push(.{ .data = .{ .clipboard_data = .{ .request = req, .target = target, .mime = p.core.events.dupe(r.mime) orelse "", .bytes = utf8 } } });
            } else answer(p, target, r.mime, req, r.data.items);
        },
        .targets => if (ok) storeTargets(p, r.slot, r.data.items),
        .drop => deliverDrop(p, if (ok) r.data.items else null),
    }
    startNext(p, r.slot);
}

fn storeTargets(p: *x11.Platform, slot: Slot, data: []const u8) void {
    const list = &p.sel.foreign[@backingInt(slot)];
    appendNames(p, list, std.mem.bytesAsSlice(c_ulong, data[0 .. data.len - data.len % @sizeOf(c_ulong)]));
}

/// Replace `list` with the names of `offered`, leaving out ICCCM's own
/// targets.
fn appendNames(p: *x11.Platform, list: *std.ArrayList([]const u8), offered: []align(1) const c_ulong) void {
    freeNames(p.alloc, list);
    var atoms: [256]Atom = undefined;
    var n: usize = 0;
    for (offered) |atom| {
        const at = &p.atoms;
        if (atom == at.TARGETS or atom == at.TIMESTAMP or atom == at.MULTIPLE or atom == at.SAVE_TARGETS or atom == abi.None or n == atoms.len) continue;
        atoms[n] = atom;
        n += 1;
    }
    var names: [256]?[*:0]u8 = @splat(null);
    if (n == 0) return;
    _ = p.x.XGetAtomNames(p.dpy, &atoms, @intCast(n), &names);
    var saw_utf8 = false;
    var saw_canonical = false;
    for (names[0..n]) |name_z| {
        const name = name_z orelse continue;
        defer _ = p.x.XFree(name);
        const s = std.mem.span(name);
        saw_utf8 = saw_utf8 or std.mem.eql(u8, s, "UTF8_STRING");
        saw_canonical = saw_canonical or std.mem.eql(u8, s, types.text_mime);
        const copy = p.alloc.dupe(u8, s) catch continue;
        list.append(p.alloc, copy) catch p.alloc.free(copy);
    }
    // Readers ask for the canonical MIME; UTF8_STRING serves it.
    if (saw_utf8 and !saw_canonical) {
        const copy = p.alloc.dupe(u8, types.text_mime) catch return;
        list.insert(p.alloc, 0, copy) catch p.alloc.free(copy);
    }
}

pub fn expire(p: *x11.Platform, now: u64) void {
    var i: usize = 0;
    while (i < p.sel.reads.items.len) {
        const r = &p.sel.reads.items[i];
        if (r.started and now >= r.deadline) {
            r.fallback = true;
            fail(p, i);
            continue;
        }
        i += 1;
    }
    i = 0;
    while (i < p.sel.sends.items.len) {
        if (now >= p.sel.sends.items[i].deadline) {
            p.alloc.free(p.sel.sends.items[i].bytes);
            _ = p.sel.sends.swapRemove(i);
            continue;
        }
        i += 1;
    }
}

fn latin1ToUtf8(a: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = try .initCapacity(a, bytes.len);
    for (bytes) |b| {
        var buf: [2]u8 = undefined;
        const n = std.unicode.utf8Encode(b, &buf) catch unreachable;
        try out.appendSlice(a, buf[0..n]);
    }
    return out.items;
}

// ---- XDND drop target ------------------------------------------------------

pub fn actionAtom(p: *const x11.Platform, action: types.DragAction) Atom {
    return switch (action) {
        .none => abi.None,
        .copy => p.atoms.XdndActionCopy,
        .move => p.atoms.XdndActionMove,
        .link => p.atoms.XdndActionLink,
    };
}

/// Unknown actions count as copies, as the protocol asks.
pub fn atomAction(p: *const x11.Platform, atom: Atom) types.DragAction {
    if (atom == p.atoms.XdndActionMove) return .move;
    if (atom == p.atoms.XdndActionLink) return .link;
    return if (atom == abi.None) .none else .copy;
}

/// Tell the source what a drop would do now.
pub fn sendStatus(p: *x11.Platform, w: *x11.Window) void {
    const d = &p.sel.drag;
    if (d.source == 0 or d.xwin != w.xwin) return;
    const action: types.DragAction = if (d.type == abi.None) .none else w.win.drop_action;
    // Bit 1 asks for a position message on every move.
    sendTo(p, d.source, p.atoms.XdndStatus, .{ @bitCast(w.xwin), if (action != .none) 3 else 2, 0, 0, @bitCast(actionAtom(p, action)) });
}

/// Handle an Xdnd client message for `w`. Returns false for other messages.
pub fn onXdnd(p: *x11.Platform, w: *x11.Window, ev: *const abi.ClientMessageEvent) bool {
    const at = &p.atoms;
    const d = &p.sel.drag;
    const t = ev.message_type;
    const source: XWindow = @bitCast(ev.l[0]);
    if (t == at.XdndEnter) {
        d.clear(p.alloc);
        d.source = source;
        d.window = w.win.id;
        d.xwin = w.xwin;
        d.version = ev.l[1] >> 24;
        w.win.drop_action = .copy;
        if (ev.l[1] & 1 != 0) {
            if (p.getProp(source, at.XdndTypeList, abi.XA.ATOM, false)) |list| {
                defer list.deinit(p);
                pickType(p, w, list.longs());
            }
        } else {
            const offered = [3]c_ulong{ @bitCast(ev.l[2]), @bitCast(ev.l[3]), @bitCast(ev.l[4]) };
            pickType(p, w, &offered);
        }
    } else if (t == at.XdndPosition) {
        if (source != d.source) return true;
        const packed_xy: c_ulong = @bitCast(ev.l[2]);
        var wx: c_int = 0;
        var wy: c_int = 0;
        var child: XWindow = 0;
        _ = p.x.XTranslateCoordinates(p.dpy, p.root, w.xwin, @intCast(packed_xy >> 16 & 0xffff), @intCast(packed_xy & 0xffff), &wx, &wy, &child);
        d.x = @as(f32, @floatFromInt(wx)) / p.scale;
        d.y = @as(f32, @floatFromInt(wy)) / p.scale;
        sendStatus(p, w);
        if (d.type != abi.None) {
            const mimes_now = if (d.entered) &.{} else p.core.events.dupeList(d.mimes.items);
            p.core.push(.{ .window = w.win.id, .data = .{ .drop = .{ .phase = if (d.entered) .motion else .enter, .x = d.x, .y = d.y, .mimes = mimes_now } } });
            d.entered = true;
        }
    } else if (t == at.XdndLeave) {
        if (source != d.source) return true;
        if (d.entered) p.core.push(.{ .window = w.win.id, .data = .{ .drop = .{ .phase = .leave, .x = d.x, .y = d.y } } });
        d.clear(p.alloc);
    } else if (t == at.XdndDrop) {
        if (source != d.source) return true;
        if (d.type == abi.None or w.win.drop_action == .none) {
            sendTo(p, source, at.XdndFinished, .{ @bitCast(w.xwin), 0, 0, 0, 0 });
            if (d.entered) p.core.push(.{ .window = w.win.id, .data = .{ .drop = .{ .phase = .leave, .x = d.x, .y = d.y } } });
            d.clear(p.alloc);
            return true;
        }
        d.time = if (d.version >= 1) @bitCast(ev.l[2]) else abi.CurrentTime;
        p.sel.reads.append(p.alloc, .{ .slot = .dnd, .kind = .drop, .target = d.type }) catch {
            deliverDrop(p, null);
            return true;
        };
        startNext(p, .dnd);
    } else return false;
    return true;
}

/// Remember the offered types and choose the one to read.
fn pickType(p: *x11.Platform, w: *x11.Window, offered: []const c_ulong) void {
    const d = &p.sel.drag;
    appendNames(p, &d.mimes, offered);
    const i = w.win.pickDropType(d.mimes.items) orelse return;
    d.type = readAtom(p, d.mimes.items[i]);
    // The canonical text type may stand in for UTF8_STRING or be offered itself.
    if (std.mem.indexOfScalar(c_ulong, offered, d.type) == null) d.type = p.intern(d.mimes.items[i]);
}

fn sendTo(p: *x11.Platform, dest: XWindow, message: Atom, l: [5]c_long) void {
    var ev: abi.XEvent = .{ .client = .{
        .h = .{ .type = abi.ClientMessage, .serial = 0, .send_event = 1, .display = p.dpy },
        .window = dest,
        .message_type = message,
        .format = 32,
        .l = l,
    } };
    _ = p.x.XSendEvent(p.dpy, dest, 0, 0, &ev);
}

fn deliverDrop(p: *x11.Platform, data: ?[]const u8) void {
    const d = &p.sel.drag;
    defer d.clear(p.alloc);
    const q = &p.core.events;
    var action: types.DragAction = .none;
    if (p.findWindowById(d.window)) |w| {
        var ev: types.DropEvent = .{ .phase = .drop, .x = d.x, .y = d.y };
        if (w.win.pickDropType(d.mimes.items)) |i| ev.mime = q.dupe(d.mimes.items[i]) orelse "";
        if (data) |bytes| {
            action = w.win.drop_action;
            ev.action = action;
            ev.bytes = q.dupe(bytes);
            if (std.mem.eql(u8, ev.mime, types.uri_list_mime)) {
                const parsed = uris.parse(q.payloadAllocator(), bytes) catch uris.List{};
                ev.paths = parsed.paths;
                ev.text = parsed.text;
            } else if (os.isTextMime(ev.mime)) ev.text = ev.bytes;
        }
        p.core.push(.{ .window = d.window, .data = .{ .drop = ev } });
    }
    sendTo(p, d.source, p.atoms.XdndFinished, .{ @bitCast(d.xwin), @intFromBool(action != .none), @bitCast(actionAtom(p, action)), 0, 0 });
}

test "latin-1 to utf-8" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectEqualStrings("café", try latin1ToUtf8(arena.allocator(), "caf\xe9"));
}

test {
    _ = uris;
}
