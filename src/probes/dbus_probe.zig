//! `zig build dbus-probe -- <mode> [options]`: scripted end-to-end checks of
//! zer0's D-Bus client against a real bus (see scripts/verify_os_dbus.sh).
//!
//!   selftest                 connect, Hello, ListNames, errors, async calls,
//!                            RequestName, a signal and a call between two
//!                            connections; prints `ok <check>` or `fail <check>`
//!   serve [--ms N]           own org.zer0.Probe and export /org/zer0/Probe
//!                            (Echo, Add, Describe, EmitTick, Quit, Introspect)
//!   portal [--scheme N] [--no-readone] [--ms N]
//!                            a fake org.freedesktop.portal.Desktop Settings
//!                            service; org.zer0.FakePortal.SetScheme(u) changes
//!                            color-scheme and emits SettingChanged
//!   watch [--ms N] [--changes K]
//!                            print what zer0.os reports for the desktop
//!                            appearance, then every theme change
const std = @import("std");
const zer0 = @import("zer0");
const os = zer0.os;
const dbus = os.dbus;

const second = std.time.ns_per_s;
var out: *std.Io.Writer = undefined;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    var args = try init.minimal.args.iterateAllocator(gpa);
    defer args.deinit();
    _ = args.next();
    const mode = args.next() orelse return error.MissingMode;
    var ms: u64 = 10_000;
    var scheme: u32 = 1;
    var readone = true;
    var changes: usize = std.math.maxInt(usize);
    while (args.next()) |a| {
        if (std.mem.eql(u8, a, "--ms")) {
            ms = try std.fmt.parseInt(u64, args.next() orelse return error.MissingValue, 10);
        } else if (std.mem.eql(u8, a, "--scheme")) {
            scheme = try std.fmt.parseInt(u32, args.next() orelse return error.MissingValue, 10);
        } else if (std.mem.eql(u8, a, "--no-readone")) {
            readone = false;
        } else if (std.mem.eql(u8, a, "--changes")) {
            changes = try std.fmt.parseInt(usize, args.next() orelse return error.MissingValue, 10);
        } else return error.UnknownOption;
    }
    var out_buf: [4096]u8 = undefined;
    var fw = std.Io.File.stdout().writer(init.io, &out_buf);
    out = &fw.interface;
    defer out.flush() catch {};
    if (std.mem.eql(u8, mode, "help") or std.mem.eql(u8, mode, "--help")) return say("modes: selftest, serve, portal, watch (see src/probes/dbus_probe.zig)", .{});
    if (std.mem.eql(u8, mode, "selftest")) return selftest(gpa);
    if (std.mem.eql(u8, mode, "serve")) return serve(gpa, ms);
    if (std.mem.eql(u8, mode, "portal")) return portal(gpa, ms, scheme, readone);
    if (std.mem.eql(u8, mode, "watch")) return watch(gpa, ms, changes);
    return error.UnknownMode;
}

fn say(comptime fmt: []const u8, a: anytype) void {
    out.print(fmt ++ "\n", a) catch {};
    out.flush() catch {};
}

fn check(name: []const u8, ok: bool) void {
    say("{s} {s}", .{ if (ok) "ok" else "fail", name });
}

const bus_header = dbus.methodCall("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "");

fn busCall(member: []const u8) dbus.Header {
    var h = bus_header;
    h.member = member;
    return h;
}

fn selftest(gpa: std.mem.Allocator) !void {
    var a = try dbus.Connection.session(gpa, .{});
    defer a.deinit();
    check("hello", a.uniqueName().len > 1 and a.uniqueName()[0] == ':');
    say("name {s}", .{a.uniqueName()});

    {
        const reply = try a.call(busCall("ListNames"), second);
        var r = reply.reader();
        var names = try r.array();
        var saw_bus = false;
        var saw_self = false;
        var count: usize = 0;
        while (names.more()) : (count += 1) {
            const n = try names.string();
            saw_bus = saw_bus or std.mem.eql(u8, n, "org.freedesktop.DBus");
            saw_self = saw_self or std.mem.eql(u8, n, a.uniqueName());
        }
        check("listnames", reply.kind == .method_return and saw_bus and saw_self);
        say("names {d}", .{count});
    }
    {
        const reply = try a.call(busCall("GetId"), second);
        var r = reply.reader();
        check("getid", (try r.string()).len == 32);
    }
    {
        const reply = try a.call(busCall("NoSuchMethod"), second);
        check("error-reply", reply.kind == .error_reply and std.mem.eql(u8, reply.error_name.?, "org.freedesktop.DBus.Error.UnknownMethod"));
    }
    {
        // Three calls in flight at once, replies matched by serial.
        const s1 = try a.sendArgs(busCall("GetNameOwner"), .{"org.freedesktop.DBus"});
        const s2 = try a.sendArgs(busCall("NameHasOwner"), .{a.uniqueName()});
        const s3 = try a.send(busCall("GetId"));
        var got: u3 = 0;
        const deadline = nowNs() + second;
        while (got != 0b111 and nowNs() < deadline) {
            _ = try a.wait(deadline -| nowNs());
            while (try a.dispatch()) |m| {
                var r = m.reader();
                if (m.isReplyTo(s1) and std.mem.eql(u8, try r.string(), "org.freedesktop.DBus")) got |= 1;
                if (m.isReplyTo(s2) and try r.boolean()) got |= 2;
                if (m.isReplyTo(s3) and (try r.string()).len == 32) got |= 4;
            }
        }
        check("async", got == 0b111);
    }

    var b = try dbus.Connection.session(gpa, .{});
    defer b.deinit();
    check("request-name", try b.requestName("org.zer0.ProbeB", .{ .do_not_queue = true }, second) == .primary_owner);
    check("request-name-taken", try a.requestName("org.zer0.ProbeB", .{ .do_not_queue = true }, second) == .exists);
    {
        try b.addMatch(.{ .interface = "org.zer0.Probe", .member = "Tick" });
        // A round trip guarantees the bus has the match before A emits.
        _ = try b.call(busCall("GetId"), second);
        var w = a.writer();
        try w.put("hi");
        try w.put(@as([]const dbus.DictEntry([]const u8, dbus.Variant(u32)), &.{.{ .key = "n", .value = .{ .value = 7 } }}));
        try w.put(@as([]const struct { []const u8, dbus.ObjectPath }, &.{.{ ":1.1", .{ .path = "/org/a11y/atspi/accessible/root" } }}));
        _ = try a.send(dbus.signal("/org/zer0/Probe", "org.zer0.Probe", "Tick"));
        var ok = false;
        const deadline = nowNs() + second;
        while (!ok and nowNs() < deadline) {
            _ = try b.wait(deadline -| nowNs());
            while (try b.dispatch()) |m| {
                if (!m.isSignal("org.zer0.Probe", "Tick")) continue;
                var r = m.reader();
                const s = try r.string();
                var dict = try r.array();
                var e = try dict.dictEntry();
                const k = try e.string();
                var v = try e.variant();
                const n = try v.uint32();
                var arr = try r.array();
                const so = try arr.read(struct { []const u8, dbus.ObjectPath });
                ok = std.mem.eql(u8, m.signature, "sa{sv}a(so)") and std.mem.eql(u8, s, "hi") and std.mem.eql(u8, k, "n") and n == 7 and
                    std.mem.eql(u8, so[1].path, "/org/a11y/atspi/accessible/root") and std.mem.eql(u8, m.sender.?, a.uniqueName());
            }
        }
        check("signal", ok);
    }
    {
        // A calls B through the bus; B answers from its own dispatch loop.
        const serial = try a.sendArgs(dbus.methodCall("org.zer0.ProbeB", "/org/zer0/B", "org.zer0.Probe", "Echo"), .{ "ping ✓", @as(i64, -5) });
        var answered = false;
        const deadline = nowNs() + second;
        while (!answered and nowNs() < deadline) {
            _ = try b.wait(deadline -| nowNs());
            while (try b.dispatch()) |m| {
                if (!m.isCall("org.zer0.Probe", "Echo")) continue;
                var r = m.reader();
                const args = try r.readArgs(struct { []const u8, i64 });
                try b.writer().args(args);
                try b.reply(&m);
                answered = true;
            }
        }
        const reply = try a.waitReply(serial, second);
        var r = reply.reader();
        const back = try r.readArgs(struct { []const u8, i64 });
        check("call-roundtrip", answered and std.mem.eql(u8, back[0], "ping ✓") and back[1] == -5);
    }
}

fn nowNs() u64 {
    var ts: std.c.timespec = undefined;
    _ = std.c.clock_gettime(.MONOTONIC, &ts);
    return @as(u64, @intCast(ts.sec)) * second + @as(u64, @intCast(ts.nsec));
}

const introspect_xml =
    \\<!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN"
    \\ "http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
    \\<node>
    \\  <interface name="org.zer0.Probe">
    \\    <method name="Echo"><arg type="s" direction="in"/><arg type="s" direction="out"/></method>
    \\    <method name="Add"><arg type="i" direction="in"/><arg type="i" direction="in"/><arg type="i" direction="out"/></method>
    \\    <method name="Describe"><arg type="a{sv}" direction="out"/></method>
    \\    <method name="EmitTick"><arg type="s" direction="in"/></method>
    \\    <method name="Quit"/>
    \\    <signal name="Tick"><arg type="s"/></signal>
    \\  </interface>
    \\  <interface name="org.freedesktop.DBus.Introspectable">
    \\    <method name="Introspect"><arg type="s" direction="out"/></method>
    \\  </interface>
    \\  <interface name="org.freedesktop.DBus.Peer">
    \\    <method name="Ping"/>
    \\  </interface>
    \\</node>
    \\
;

fn serve(gpa: std.mem.Allocator, ms: u64) !void {
    var c = try dbus.Connection.session(gpa, .{});
    defer c.deinit();
    if (try c.requestName("org.zer0.Probe", .{ .do_not_queue = true }, second) != .primary_owner) return error.NameTaken;
    try c.addMatch(.{ .interface = "org.zer0.External", .member = "Poke" });
    _ = try c.call(busCall("GetId"), second);
    say("ready {s}", .{c.uniqueName()});
    const deadline = nowNs() + ms * std.time.ns_per_ms;
    while (nowNs() < deadline) {
        _ = try c.wait(deadline -| nowNs());
        while (try c.dispatch()) |m| {
            if (m.isSignal("org.zer0.External", "Poke")) {
                var r = m.reader();
                say("got-signal {s}", .{r.string() catch "?"});
                continue;
            }
            if (m.kind != .method_call) continue;
            say("call {s}", .{m.member.?});
            if (try c.handlePeer(&m)) continue;
            if (!std.mem.eql(u8, m.path.?, "/org/zer0/Probe")) {
                try c.replyError(&m, "org.freedesktop.DBus.Error.UnknownObject", "No such object");
                continue;
            }
            if (!try serveCall(&c, &m)) {
                say("quit", .{});
                return;
            }
        }
    }
}

const invalid_args = "org.freedesktop.DBus.Error.InvalidArgs";

/// Answer one call to /org/zer0/Probe. False after Quit.
fn serveCall(c: *dbus.Connection, m: *const dbus.Message) !bool {
    var r = m.reader();
    if (m.isCall("org.freedesktop.DBus.Introspectable", "Introspect")) {
        try c.writer().put(introspect_xml);
    } else if (m.isCall("org.zer0.Probe", "Echo")) {
        const s = r.string() catch return reject(c, m, "expected s");
        try c.writer().put(s);
    } else if (m.isCall("org.zer0.Probe", "Add")) {
        const v = r.readArgs(struct { i32, i32 }) catch return reject(c, m, "expected ii");
        try c.writer().put(v[0] +% v[1]);
    } else if (m.isCall("org.zer0.Probe", "Describe")) {
        const w = c.writer();
        try w.beginArray("{sv}");
        try w.put(dbus.DictEntry([]const u8, dbus.Variant([]const u8)){ .key = "name", .value = .{ .value = "zer0" } });
        try w.put(dbus.DictEntry([]const u8, dbus.Variant(u32)){ .key = "version", .value = .{ .value = 1 } });
        try w.put(dbus.DictEntry([]const u8, dbus.Variant(f64)){ .key = "ratio", .value = .{ .value = 0.5 } });
        try w.endArray();
    } else if (m.isCall("org.zer0.Probe", "EmitTick")) {
        const s = r.string() catch return reject(c, m, "expected s");
        try c.reply(m);
        // `s` still points into the call: sending does not touch input.
        _ = try c.sendArgs(dbus.signal("/org/zer0/Probe", "org.zer0.Probe", "Tick"), .{s});
        return true;
    } else if (m.isCall("org.zer0.Probe", "Quit")) {
        try c.reply(m);
        while (!try c.flush()) _ = try c.wait(10 * std.time.ns_per_ms);
        return false;
    } else {
        try c.replyError(m, "org.freedesktop.DBus.Error.UnknownMethod", "Unknown method");
        return true;
    }
    try c.reply(m);
    return true;
}

fn reject(c: *dbus.Connection, m: *const dbus.Message, text: []const u8) !bool {
    try c.replyError(m, invalid_args, text);
    return true;
}

const FakePortal = struct {
    scheme: u32,
    readone: bool,

    fn writeValue(self: *const FakePortal, w: *dbus.Writer, ns: []const u8, key: []const u8) !bool {
        const V = dbus.Variant;
        const appearance = std.mem.eql(u8, ns, "org.freedesktop.appearance");
        if (appearance and std.mem.eql(u8, key, "color-scheme")) {
            try w.put(V(u32){ .value = self.scheme });
        } else if (appearance and std.mem.eql(u8, key, "accent-color")) {
            try w.put(V(struct { f64, f64, f64 }){ .value = .{ 0.25, 0.5, 0.75 } });
        } else if (appearance and std.mem.eql(u8, key, "contrast")) {
            try w.put(V(u32){ .value = 1 });
        } else if (std.mem.eql(u8, ns, "org.gnome.desktop.interface") and std.mem.eql(u8, key, "enable-animations")) {
            try w.put(V(bool){ .value = false });
        } else return false;
        return true;
    }
};

fn portal(gpa: std.mem.Allocator, ms: u64, scheme: u32, readone: bool) !void {
    var c = try dbus.Connection.session(gpa, .{});
    defer c.deinit();
    if (try c.requestName("org.freedesktop.portal.Desktop", .{ .do_not_queue = true }, second) != .primary_owner) return error.NameTaken;
    var p: FakePortal = .{ .scheme = scheme, .readone = readone };
    say("ready {s}", .{c.uniqueName()});
    const deadline = nowNs() + ms * std.time.ns_per_ms;
    while (nowNs() < deadline) {
        _ = try c.wait(deadline -| nowNs());
        while (try c.dispatch()) |m| {
            if (m.kind != .method_call) continue;
            say("call {s}", .{m.member.?});
            if (try c.handlePeer(&m)) continue;
            try portalCall(&c, &p, &m);
        }
    }
}

fn portalCall(c: *dbus.Connection, p: *FakePortal, m: *const dbus.Message) !void {
    var r = m.reader();
    const legacy = m.isCall("org.freedesktop.portal.Settings", "Read");
    if (legacy or (p.readone and m.isCall("org.freedesktop.portal.Settings", "ReadOne"))) {
        const k = r.readArgs(struct { []const u8, []const u8 }) catch return c.replyError(m, invalid_args, "expected ss");
        const w = c.writer();
        if (legacy) try w.beginVariant("v");
        if (!try p.writeValue(w, k[0], k[1])) return c.replyError(m, "org.freedesktop.portal.Error.NotFound", "Requested setting not found");
        if (legacy) try w.endVariant();
        try c.reply(m);
    } else if (m.isCall("org.zer0.FakePortal", "SetScheme")) {
        p.scheme = r.uint32() catch return c.replyError(m, invalid_args, "expected u");
        try c.reply(m);
        const w = c.writer();
        try w.args(.{ "org.freedesktop.appearance", "color-scheme" });
        _ = try p.writeValue(w, "org.freedesktop.appearance", "color-scheme");
        _ = try c.send(dbus.signal("/org/freedesktop/portal/desktop", "org.freedesktop.portal.Settings", "SettingChanged"));
        say("scheme {d}", .{p.scheme});
    } else try c.replyError(m, "org.freedesktop.DBus.Error.UnknownMethod", "Unknown method");
}

fn watch(gpa: std.mem.Allocator, ms: u64, max_changes: usize) !void {
    const t0 = nowNs();
    const plat = try os.Platform.init(.{ .allocator = gpa, .backend = .headless });
    const init_us = (nowNs() - t0) / std.time.ns_per_us;
    defer plat.deinit();
    const s = &plat.system;
    var accent_buf: [64]u8 = undefined;
    const accent = if (s.accent) |c| try std.fmt.bufPrint(&accent_buf, "{d:.2},{d:.2},{d:.2}", .{ c[0], c[1], c[2] }) else "none";
    say("theme {s} accent {s} contrast {} reduce-motion {} bus {} init-us {d}", .{ @tagName(plat.theme()), accent, s.high_contrast, s.reduce_motion, plat.system.fd() != null, init_us });
    var seen: usize = 0;
    const deadline = nowNs() + ms * std.time.ns_per_ms;
    while (seen < max_changes) {
        const t = nowNs();
        if (t >= deadline) break;
        plat.pump(deadline - t);
        while (plat.next()) |ev| switch (ev.data) {
            .theme_changed => |th| {
                seen += 1;
                say("theme-changed {s}", .{@tagName(th)});
            },
            .appearance_changed => |a| say("appearance-changed theme {s} contrast {} reduce-motion {}", .{ @tagName(a.theme), a.high_contrast, a.reduce_motion }),
            else => {},
        };
    }
}
