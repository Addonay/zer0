//! X11 displays from XRandR 1.5 monitors, with one-display fallback for
//! servers without RandR. Ids stay stable across hotplug by keying them on
//! the monitor's first output (or its name when it has none).
const std = @import("std");
const types = @import("../types.zig");
const abi = @import("x11_abi.zig");
const x11 = @import("x11.zig");

const Key = struct { key: u64, id: types.DisplayId };

pub const Displays = struct {
    list: []types.Display = &.{},
    arena: std.heap.ArenaAllocator,
    keys: std.ArrayList(Key) = .empty,
    next_id: u32 = 1,

    pub fn init(allocator: std.mem.Allocator) Displays {
        return .{ .arena = .init(allocator) };
    }

    pub fn deinit(self: *Displays, allocator: std.mem.Allocator) void {
        self.keys.deinit(allocator);
        self.arena.deinit();
    }

    fn idFor(self: *Displays, allocator: std.mem.Allocator, key: u64) types.DisplayId {
        for (self.keys.items) |k| if (k.key == key) return k.id;
        const id: types.DisplayId = @fromBackingInt(self.next_id);
        self.next_id += 1;
        self.keys.append(allocator, .{ .key = key, .id = id }) catch {};
        return id;
    }

    /// Display under a point in desktop logical coordinates, else the primary.
    pub fn at(self: *const Displays, x: f32, y: f32) types.DisplayId {
        for (self.list) |d| if (d.bounds.contains(x, y)) return d.id;
        return if (self.list.len > 0) self.list[0].id else .none;
    }

    /// Re-query the server. With `notify`, push added, removed and changed
    /// events against the previous list.
    pub fn refresh(self: *Displays, p: *x11.Platform, notify: bool) void {
        var next: std.heap.ArenaAllocator = .init(p.alloc);
        const a = next.allocator();
        var out: std.ArrayList(types.Display) = .empty;
        if (p.rr) |*rr| queryRandr(self, p, rr, a, &out);
        if (out.items.len == 0) out.append(a, screenDisplay(self, p)) catch {};
        const work = workArea(p);
        for (out.items) |*d| {
            d.work_area = d.bounds;
            if (work) |w| d.work_area = intersect(d.bounds, w);
        }
        std.mem.sort(types.Display, out.items, {}, struct {
            fn lt(_: void, l: types.Display, r: types.Display) bool {
                if (l.primary != r.primary) return l.primary;
                return l.bounds.x < r.bounds.x or (l.bounds.x == r.bounds.x and l.bounds.y < r.bounds.y);
            }
        }.lt);
        if (out.items.len > 0 and !out.items[0].primary) out.items[0].primary = true;

        if (notify) {
            for (out.items) |d| {
                const old = find(self.list, d.id) orelse {
                    p.core.push(.{ .data = .{ .display_added = d.id } });
                    continue;
                };
                if (!same(old, d)) p.core.push(.{ .data = .{ .display_changed = d.id } });
            }
            for (self.list) |d| if (find(out.items, d.id) == null) p.core.push(.{ .data = .{ .display_removed = d.id } });
        }
        self.arena.deinit();
        self.arena = next;
        self.list = out.items;
    }
};

fn find(list: []const types.Display, id: types.DisplayId) ?types.Display {
    for (list) |d| if (d.id == id) return d;
    return null;
}

fn same(a: types.Display, b: types.Display) bool {
    return std.meta.eql(a.bounds, b.bounds) and std.meta.eql(a.work_area, b.work_area) and
        a.pixels.eql(b.pixels) and a.scale == b.scale and a.refresh_mhz == b.refresh_mhz and
        a.orientation == b.orientation and a.primary == b.primary and a.modes.len == b.modes.len and
        std.mem.eql(u8, a.name, b.name);
}

fn intersect(a: types.LogicalRect, b: types.LogicalRect) types.LogicalRect {
    const x0 = @max(a.x, b.x);
    const y0 = @max(a.y, b.y);
    const x1 = @min(a.x + a.width, b.x + b.width);
    const y1 = @min(a.y + a.height, b.y + b.height);
    if (x1 <= x0 or y1 <= y0) return a;
    return .{ .x = x0, .y = y0, .width = x1 - x0, .height = y1 - y0 };
}

fn logicalRect(p: *const x11.Platform, x: c_int, y: c_int, w: c_int, h: c_int) types.LogicalRect {
    const s = p.scale;
    return .{ .x = @as(f32, @floatFromInt(x)) / s, .y = @as(f32, @floatFromInt(y)) / s, .width = @as(f32, @floatFromInt(w)) / s, .height = @as(f32, @floatFromInt(h)) / s };
}

fn screenDisplay(self: *Displays, p: *x11.Platform) types.Display {
    const w = p.x.XDisplayWidth(p.dpy, p.screen);
    const h = p.x.XDisplayHeight(p.dpy, p.screen);
    return .{
        .id = self.idFor(p.alloc, 0),
        .name = "screen",
        .description = "X11 screen",
        .bounds = logicalRect(p, 0, 0, w, h),
        .pixels = .{ .width = @intCast(w), .height = @intCast(h) },
        .scale = p.scale,
        .physical_mm = .{ @intCast(@max(0, p.x.XDisplayWidthMM(p.dpy, p.screen))), @intCast(@max(0, p.x.XDisplayHeightMM(p.dpy, p.screen))) },
        .primary = true,
    };
}

/// Refresh rate in millihertz from a mode's timings.
pub fn refreshMhz(m: abi.RRModeInfo) u32 {
    var v_total: u64 = m.v_total;
    if (m.flags & abi.RR.DoubleScan != 0) v_total *= 2;
    var dots = @as(u64, m.h_total) * v_total;
    if (m.flags & abi.RR.Interlace != 0) dots /= 2;
    if (dots == 0) return 0;
    return @intCast((@as(u64, m.dot_clock) * 1000 + dots / 2) / dots);
}

fn modeById(res: *const abi.RRScreenResources, id: abi.XID) ?abi.RRModeInfo {
    for (res.modes[0..@intCast(res.nmode)]) |m| if (m.id == id) return m;
    return null;
}

fn queryRandr(self: *Displays, p: *x11.Platform, rr: *const abi.Xrandr, a: std.mem.Allocator, out: *std.ArrayList(types.Display)) void {
    var res = rr.XRRGetScreenResourcesCurrent(p.dpy, p.root) orelse return;
    defer rr.XRRFreeScreenResources(res);
    // The cached query can report no outputs before the first full probe.
    if (res.noutput == 0) {
        if (rr.XRRGetScreenResources(p.dpy, p.root)) |full| {
            rr.XRRFreeScreenResources(res);
            res = full;
        }
    }
    const get = rr.XRRGetMonitors orelse return queryOutputs(self, p, rr, res, a, out);
    const free = rr.XRRFreeMonitors orelse return;
    var n: c_int = 0;
    const mons = get(p.dpy, p.root, 1, &n) orelse return;
    defer free(mons);
    // Servers whose CRTCs report no active monitor (Xvfb) still list outputs.
    if (n == 0) return queryOutputs(self, p, rr, res, a, out);
    for (mons[0..@intCast(n)]) |m| {
        var d: types.Display = .{
            .id = .none,
            .bounds = logicalRect(p, m.x, m.y, m.width, m.height),
            .pixels = .{ .width = @intCast(@max(0, m.width)), .height = @intCast(@max(0, m.height)) },
            .scale = p.scale,
            .physical_mm = .{ @intCast(@max(0, m.mwidth)), @intCast(@max(0, m.mheight)) },
            .primary = m.primary != 0,
        };
        if (p.x.XGetAtomName(p.dpy, m.name)) |name| {
            d.name = a.dupe(u8, std.mem.span(name)) catch "";
            _ = p.x.XFree(name);
        }
        var key: u64 = @as(u64, m.name) | (1 << 63);
        if (m.noutput > 0) {
            key = m.outputs[0];
            describeOutput(p, rr, res, m.outputs[0], a, &d);
        }
        d.id = self.idFor(p.alloc, key);
        out.append(a, d) catch return;
    }
}

/// RandR before 1.5: one display per active CRTC-driven output.
fn queryOutputs(self: *Displays, p: *x11.Platform, rr: *const abi.Xrandr, res: *abi.RRScreenResources, a: std.mem.Allocator, out: *std.ArrayList(types.Display)) void {
    const primary = rr.XRRGetOutputPrimary(p.dpy, p.root);
    for (res.outputs[0..@intCast(res.noutput)]) |o| {
        const info = rr.XRRGetOutputInfo(p.dpy, res, o) orelse continue;
        defer rr.XRRFreeOutputInfo(info);
        if (info.connection != 0 or info.crtc == 0) continue;
        const crtc = rr.XRRGetCrtcInfo(p.dpy, res, info.crtc) orelse continue;
        defer rr.XRRFreeCrtcInfo(crtc);
        var d: types.Display = .{
            .id = self.idFor(p.alloc, o),
            .bounds = logicalRect(p, crtc.x, crtc.y, @intCast(crtc.width), @intCast(crtc.height)),
            .pixels = .{ .width = crtc.width, .height = crtc.height },
            .scale = p.scale,
            .primary = o == primary,
        };
        describeOutput(p, rr, res, o, a, &d);
        out.append(a, d) catch return;
    }
}

fn describeOutput(p: *x11.Platform, rr: *const abi.Xrandr, res: *abi.RRScreenResources, output: abi.XID, a: std.mem.Allocator, d: *types.Display) void {
    const info = rr.XRRGetOutputInfo(p.dpy, res, output) orelse return;
    defer rr.XRRFreeOutputInfo(info);
    d.name = a.dupe(u8, info.name[0..@intCast(info.name_len)]) catch d.name;
    d.description = d.name;
    if (d.physical_mm[0] == 0) d.physical_mm = .{ @intCast(info.mm_width), @intCast(info.mm_height) };
    var current: abi.XID = 0;
    var rotated = false;
    if (info.crtc != 0) {
        if (rr.XRRGetCrtcInfo(p.dpy, res, info.crtc)) |crtc| {
            defer rr.XRRFreeCrtcInfo(crtc);
            current = crtc.mode;
            const rot = crtc.rotation;
            rotated = rot & (abi.RR.Rotate_90 | abi.RR.Rotate_270) != 0;
            d.orientation = if (rot & abi.RR.Rotate_90 != 0) .portrait else if (rot & abi.RR.Rotate_180 != 0) .landscape_flipped else if (rot & abi.RR.Rotate_270 != 0) .portrait_flipped else .landscape;
        }
    }
    var modes: std.ArrayList(types.DisplayMode) = .empty;
    for (info.modes[0..@intCast(info.nmode)], 0..) |id, i| {
        const m = modeById(res, id) orelse continue;
        const dm: types.DisplayMode = .{
            .width = if (rotated) m.height else m.width,
            .height = if (rotated) m.width else m.height,
            .refresh_mhz = refreshMhz(m),
            .current = id == current,
            .preferred = i < @as(usize, @intCast(info.npreferred)),
        };
        if (dm.current) d.refresh_mhz = dm.refresh_mhz;
        modes.append(a, dm) catch break;
    }
    d.modes = modes.items;
}

/// `_NET_WORKAREA` for the current desktop, in logical points.
fn workArea(p: *x11.Platform) ?types.LogicalRect {
    var desktop: usize = 0;
    if (p.getProp(p.root, p.atoms._NET_CURRENT_DESKTOP, abi.XA.CARDINAL, false)) |cur| {
        defer cur.deinit(p);
        if (cur.longs().len > 0) desktop = cur.longs()[0];
    }
    const prop = p.getProp(p.root, p.atoms._NET_WORKAREA, abi.XA.CARDINAL, false) orelse return null;
    defer prop.deinit(p);
    const v = prop.longs();
    if (v.len < 4) return null;
    const i = if (v.len >= (desktop + 1) * 4) desktop * 4 else 0;
    return logicalRect(p, @truncate(@as(c_long, @bitCast(v[i]))), @truncate(@as(c_long, @bitCast(v[i + 1]))), @intCast(v[i + 2]), @intCast(v[i + 3]));
}

test "refresh rate from mode timings" {
    var m = std.mem.zeroes(abi.RRModeInfo);
    m.dot_clock = 148_500_000;
    m.h_total = 2200;
    m.v_total = 1125;
    try std.testing.expectEqual(@as(u32, 60000), refreshMhz(m));
    m.flags = abi.RR.Interlace;
    try std.testing.expectEqual(@as(u32, 120000), refreshMhz(m));
    m.flags = abi.RR.DoubleScan;
    try std.testing.expectEqual(@as(u32, 30000), refreshMhz(m));
    m.h_total = 0;
    try std.testing.expectEqual(@as(u32, 0), refreshMhz(m));
}

test "work area intersection" {
    const r = intersect(.{ .width = 100, .height = 100 }, .{ .y = 20, .width = 200, .height = 60 });
    try std.testing.expectEqual(@as(f32, 20), r.y);
    try std.testing.expectEqual(@as(f32, 100), r.width);
    try std.testing.expectEqual(@as(f32, 60), r.height);
}
