//! `zig build a11y-probe -- <mode> [options]`: an AT-SPI2 client written
//! with zer0's own D-Bus client, for the end-to-end checks in
//! scripts/verify_os_a11y.sh. It talks to the accessibility bus the way a
//! screen reader does: from the registry's desktop down.
//!
//!   tree                     print every object of the first zer0
//!                            application: one line per object with its
//!                            depth, path, role, name, states and interfaces,
//!                            then `check ...` lines for parent/child
//!                            consistency and `ok tree <n>`
//!   do <name>                DoAction(0) on the first object named <name>
//!   focus <name>             Component.GrabFocus on it
//!   set <name> <value>       set Value.CurrentValue on it
//!   watch [--ms N]           print zer0's Object, Focus and Window events as
//!                            `event <Member> <detail> <d1> <role> "<name>"`
//!
//! The bus address comes from AT_SPI_BUS_ADDRESS or org.a11y.Bus.GetAddress.
const std = @import("std");
const zer0 = @import("zer0").engine;
const dbus = zer0.os.dbus;

const second = std.time.ns_per_s;
const timeout = 2 * second;
var out: *std.Io.Writer = undefined;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    var args = try init.minimal.args.iterateAllocator(gpa);
    defer args.deinit();
    _ = args.next();
    const mode = args.next() orelse return error.MissingMode;
    var out_buf: [4096]u8 = undefined;
    var fw = std.Io.File.stdout().writer(init.io, &out_buf);
    out = &fw.interface;
    defer out.flush() catch {};
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    var c: Client = .{ .arena = arena_state.allocator(), .bus = try connect(gpa) };
    defer c.bus.deinit();
    if (std.mem.eql(u8, mode, "tree")) return c.tree();
    if (std.mem.eql(u8, mode, "watch")) {
        var ms: u64 = 5000;
        if (args.next()) |flag| if (std.mem.eql(u8, flag, "--ms")) {
            ms = try std.fmt.parseInt(u64, args.next() orelse return error.MissingValue, 10);
        };
        return c.watch(ms);
    }
    const name = args.next() orelse return error.MissingName;
    const obj = (try c.findByName(name)) orelse {
        say("fail no object named \"{s}\"", .{name});
        return error.NotFound;
    };
    if (std.mem.eql(u8, mode, "do")) {
        var m = try c.call(obj, "org.a11y.atspi.Action", "DoAction", .{@as(i32, 0)});
        var r = m.reader();
        say("ok do \"{s}\" -> {}", .{ name, try r.boolean() });
    } else if (std.mem.eql(u8, mode, "focus")) {
        var m = try c.call(obj, "org.a11y.atspi.Component", "GrabFocus", .{});
        var r = m.reader();
        say("ok focus \"{s}\" -> {}", .{ name, try r.boolean() });
    } else if (std.mem.eql(u8, mode, "set")) {
        const v = try std.fmt.parseFloat(f64, args.next() orelse return error.MissingValue);
        _ = try c.call(obj, "org.freedesktop.DBus.Properties", "Set", .{ "org.a11y.atspi.Value", "CurrentValue", dbus.Variant(f64){ .value = v } });
        say("ok set \"{s}\" {d}", .{ name, v });
    } else return error.UnknownMode;
}

fn say(comptime fmt: []const u8, a: anytype) void {
    out.print(fmt ++ "\n", a) catch {};
    out.flush() catch {};
}

fn connect(gpa: std.mem.Allocator) !dbus.Connection {
    if (std.c.getenv("AT_SPI_BUS_ADDRESS")) |a| return dbus.Connection.open(gpa, std.mem.span(a), .{});
    var session = try dbus.Connection.session(gpa, .{});
    defer session.deinit();
    const reply = try session.call(dbus.methodCall("org.a11y.Bus", "/org/a11y/bus", "org.a11y.Bus", "GetAddress"), timeout);
    if (reply.kind != .method_return) return error.NoA11yBus;
    var r = reply.reader();
    return dbus.Connection.open(gpa, try r.string(), .{});
}

/// An AT-SPI object reference.
const Obj = struct { bus: []const u8, path: []const u8 };

const Client = struct {
    arena: std.mem.Allocator,
    bus: dbus.Connection,

    fn call(c: *Client, o: Obj, iface: []const u8, member: []const u8, args: anytype) !dbus.Message {
        const m = try c.bus.callArgs(dbus.methodCall(o.bus, o.path, iface, member), args, timeout);
        if (m.kind == .error_reply) {
            say("fail {s}.{s} on {s}: {s} {s}", .{ iface, member, o.path, m.error_name.?, m.errorText() orelse "" });
            return error.CallFailed;
        }
        return m;
    }

    fn readRef(c: *Client, r: *dbus.Reader) !Obj {
        var s = try r.structure();
        return .{ .bus = try c.arena.dupe(u8, try s.string()), .path = try c.arena.dupe(u8, try s.objectPath()) };
    }

    fn children(c: *Client, o: Obj) ![]Obj {
        var m = try c.call(o, "org.a11y.atspi.Accessible", "GetChildren", .{});
        var r = m.reader();
        var arr = try r.array();
        var list: std.ArrayList(Obj) = .empty;
        while (arr.more()) try list.append(c.arena, try c.readRef(&arr));
        return list.items;
    }

    fn prop(c: *Client, o: Obj, iface: []const u8, name: []const u8) !dbus.Reader {
        var m = try c.call(o, "org.freedesktop.DBus.Properties", "Get", .{ iface, name });
        var r = m.reader();
        return r.variant();
    }

    fn string(c: *Client, o: Obj, iface: []const u8, name: []const u8) ![]const u8 {
        var v = try c.prop(o, iface, name);
        return c.arena.dupe(u8, try v.string());
    }

    /// The first application whose toolkit is zer0.
    fn app(c: *Client) !Obj {
        const desktop: Obj = .{ .bus = "org.a11y.atspi.Registry", .path = "/org/a11y/atspi/accessible/root" };
        for (try c.children(desktop)) |a| {
            const toolkit = c.string(a, "org.a11y.atspi.Application", "ToolkitName") catch continue;
            if (std.mem.eql(u8, toolkit, "zer0")) return a;
        }
        say("fail no zer0 application under the registry desktop", .{});
        return error.NoApp;
    }

    fn roleName(c: *Client, o: Obj) ![]const u8 {
        var m = try c.call(o, "org.a11y.atspi.Accessible", "GetRoleName", .{});
        var r = m.reader();
        return c.arena.dupe(u8, try r.string());
    }

    fn states(c: *Client, o: Obj) !u64 {
        var m = try c.call(o, "org.a11y.atspi.Accessible", "GetState", .{});
        var r = m.reader();
        var arr = try r.array();
        const lo = try arr.uint32();
        const hi = try arr.uint32();
        return @as(u64, hi) << 32 | lo;
    }

    fn interfaces(c: *Client, o: Obj) ![]const u8 {
        var m = try c.call(o, "org.a11y.atspi.Accessible", "GetInterfaces", .{});
        var r = m.reader();
        var arr = try r.array();
        var buf: std.ArrayList(u8) = .empty;
        while (arr.more()) {
            const full = try arr.string();
            if (buf.items.len > 0) try buf.append(c.arena, ',');
            try buf.appendSlice(c.arena, full["org.a11y.atspi.".len..]);
        }
        return buf.items;
    }

    fn tree(c: *Client) !void {
        const a = try c.app();
        var count: usize = 0;
        var problems: usize = 0;
        try c.walk(a, null, 0, &count, &problems);
        if (problems == 0) say("check parents and indices consistent", .{});
        say("ok tree {d}", .{count});
    }

    fn walk(c: *Client, o: Obj, parent: ?Obj, depth: usize, count: *usize, problems: *usize) !void {
        count.* += 1;
        const name = try c.string(o, "org.a11y.atspi.Accessible", "Name");
        const ifaces = try c.interfaces(o);
        var extra: std.ArrayList(u8) = .empty;
        if (std.mem.indexOf(u8, ifaces, "Value") != null) {
            var v = try c.prop(o, "org.a11y.atspi.Value", "CurrentValue");
            try extra.print(c.arena, " value={d}", .{try v.double()});
        }
        if (std.mem.indexOf(u8, ifaces, "Text") != null) {
            var m = try c.call(o, "org.a11y.atspi.Text", "GetText", .{ @as(i32, 0), @as(i32, -1) });
            var r = m.reader();
            try extra.print(c.arena, " text=\"{s}\"", .{try r.string()});
        }
        if (std.mem.indexOf(u8, ifaces, "Component") != null) {
            var m = try c.call(o, "org.a11y.atspi.Component", "GetExtents", .{@as(u32, 1)});
            var r = m.reader();
            const e = (try r.readArgs(struct { struct { i32, i32, i32, i32 } }))[0];
            try extra.print(c.arena, " extents={d},{d},{d},{d}", .{ e[0], e[1], e[2], e[3] });
            m = try c.call(o, "org.a11y.atspi.Component", "GetExtents", .{@as(u32, 0)});
            r = m.reader();
            const sc = (try r.readArgs(struct { struct { i32, i32, i32, i32 } }))[0];
            try extra.print(c.arena, " screen={d},{d}", .{ sc[0], sc[1] });
        }
        say("obj {d} {s} {s} \"{s}\" states=0x{x} ifaces={s}{s}", .{ depth, o.path, try c.roleName(o), name, try c.states(o), ifaces, extra.items });
        if (parent) |p| {
            var v = try c.prop(o, "org.a11y.atspi.Accessible", "Parent");
            const back = try c.readRef(&v);
            if (!std.mem.eql(u8, back.path, p.path)) {
                say("check-fail parent of {s} is {s}, expected {s}", .{ o.path, back.path, p.path });
                problems.* += 1;
            }
        }
        const kids = try c.children(o);
        var v = try c.prop(o, "org.a11y.atspi.Accessible", "ChildCount");
        const n = try v.int32();
        if (n != kids.len) {
            say("check-fail {s} ChildCount {d} but {d} children", .{ o.path, n, kids.len });
            problems.* += 1;
        }
        for (kids, 0..) |k, i| {
            var m = try c.call(k, "org.a11y.atspi.Accessible", "GetIndexInParent", .{});
            var r = m.reader();
            const idx = try r.int32();
            if (idx != i) {
                say("check-fail {s} index {d}, expected {d}", .{ k.path, idx, i });
                problems.* += 1;
            }
            try c.walk(k, o, depth + 1, count, problems);
        }
    }

    fn findByName(c: *Client, name: []const u8) !?Obj {
        return c.find(try c.app(), name);
    }

    fn find(c: *Client, o: Obj, name: []const u8) !?Obj {
        if (std.mem.eql(u8, try c.string(o, "org.a11y.atspi.Accessible", "Name"), name)) return o;
        for (try c.children(o)) |k| if (try c.find(k, name)) |hit| return hit;
        return null;
    }

    fn watch(c: *Client, ms: u64) !void {
        const a = try c.app();
        for ([_][]const u8{ "org.a11y.atspi.Event.Object", "org.a11y.atspi.Event.Focus", "org.a11y.atspi.Event.Window" }) |iface| {
            try c.bus.addMatch(.{ .sender = a.bus, .interface = iface });
        }
        // A round trip makes sure the matches are in place before we say so.
        _ = try c.string(a, "org.a11y.atspi.Accessible", "Name");
        say("watching {s}", .{a.bus});
        const deadline = nowNs() + ms * std.time.ns_per_ms;
        var pending: std.ArrayList(struct { member: []const u8, detail: []const u8, d1: i32, src: Obj }) = .empty;
        while (true) {
            var got = false;
            while (try c.bus.dispatch()) |m| {
                got = true;
                if (m.kind != .signal) continue;
                var r = m.reader();
                const detail = r.string() catch continue;
                const d1 = r.int32() catch continue;
                try pending.append(c.arena, .{
                    .member = try c.arena.dupe(u8, m.member.?),
                    .detail = try c.arena.dupe(u8, detail),
                    .d1 = d1,
                    .src = .{ .bus = try c.arena.dupe(u8, m.sender orelse a.bus), .path = try c.arena.dupe(u8, m.path.?) },
                });
            }
            // Describe the sources only once the burst is read: lookups
            // would otherwise interleave with the events.
            for (pending.items) |e| {
                const role = c.roleName(e.src) catch "?";
                const name = c.string(e.src, "org.a11y.atspi.Accessible", "Name") catch "?";
                say("event {s} {s} {d} {s} \"{s}\"", .{ e.member, if (e.detail.len == 0) "-" else e.detail, e.d1, role, name });
            }
            pending.clearRetainingCapacity();
            // The lookups above queue whatever arrived meanwhile; read that
            // before sleeping on the socket, or it waits for the deadline.
            if (got) continue;
            const now = nowNs();
            if (now >= deadline) break;
            if (!try c.bus.wait(deadline - now)) break;
        }
        say("ok watch", .{});
    }
};

fn nowNs() u64 {
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * second + @as(u64, @intCast(ts.nsec));
}
