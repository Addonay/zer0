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
//!   desktop [--ms N] [--no-notifications] [--no-inhibit]
//!                            a fake desktop: the FileChooser, OpenURI,
//!                            Inhibit and Notification portals,
//!                            org.freedesktop.Notifications and
//!                            org.freedesktop.ScreenSaver; logs every call
//!   client --what SCENARIO [--backend x11|wayland] [--ms N]
//!                            drive zer0.os's desktop services against it and
//!                            print what comes back (see `client`)
const std = @import("std");
const zer0 = @import("zer0").engine;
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
    var desk: DesktopOptions = .{};
    var what: []const u8 = "";
    var backend: ?os.Backend = null;
    while (args.next()) |a| {
        if (std.mem.eql(u8, a, "--ms")) {
            ms = try std.fmt.parseInt(u64, args.next() orelse return error.MissingValue, 10);
        } else if (std.mem.eql(u8, a, "--scheme")) {
            scheme = try std.fmt.parseInt(u32, args.next() orelse return error.MissingValue, 10);
        } else if (std.mem.eql(u8, a, "--no-readone")) {
            readone = false;
        } else if (std.mem.eql(u8, a, "--changes")) {
            changes = try std.fmt.parseInt(usize, args.next() orelse return error.MissingValue, 10);
        } else if (std.mem.eql(u8, a, "--no-notifications")) {
            desk.notifications = false;
        } else if (std.mem.eql(u8, a, "--no-inhibit")) {
            desk.inhibit = false;
        } else if (std.mem.eql(u8, a, "--what")) {
            what = try gpa.dupe(u8, args.next() orelse return error.MissingValue);
        } else if (std.mem.eql(u8, a, "--backend")) {
            backend = std.meta.stringToEnum(os.Backend, args.next() orelse return error.MissingValue) orelse return error.UnknownBackend;
        } else return error.UnknownOption;
    }
    var out_buf: [4096]u8 = undefined;
    var fw = std.Io.File.stdout().writer(init.io, &out_buf);
    out = &fw.interface;
    defer out.flush() catch {};
    defer if (what.len > 0) gpa.free(what);
    if (std.mem.eql(u8, mode, "help") or std.mem.eql(u8, mode, "--help")) return say("modes: selftest, serve, portal, watch, desktop, client (see src/probes/dbus_probe.zig)", .{});
    if (std.mem.eql(u8, mode, "selftest")) return selftest(gpa);
    if (std.mem.eql(u8, mode, "serve")) return serve(gpa, ms);
    if (std.mem.eql(u8, mode, "portal")) return portal(gpa, ms, scheme, readone);
    if (std.mem.eql(u8, mode, "watch")) return watch(gpa, ms, changes);
    if (std.mem.eql(u8, mode, "desktop")) return desktop(gpa, ms, desk);
    if (std.mem.eql(u8, mode, "client")) return client(gpa, ms, what, backend);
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

// ---- a fake desktop for zer0.os's desktop services -------------------------

const DesktopOptions = struct {
    /// Own org.freedesktop.Notifications; without it the portal takes them.
    notifications: bool = true,
    /// Answer the Inhibit portal; without it the call fails and the
    /// client falls back to org.freedesktop.ScreenSaver.
    inhibit: bool = true,
};

const portal_dest = "org.freedesktop.portal.Desktop";
const portal_obj = "/org/freedesktop/portal/desktop";
const request_iface = "org.freedesktop.portal.Request";

/// A live portal request, as the real portal keeps one per call.
const FakeRequest = struct {
    path: []u8,
    what: []const u8,
};

const Desktop = struct {
    gpa: std.mem.Allocator,
    c: *dbus.Connection,
    opts: DesktopOptions,
    requests: std.ArrayList(FakeRequest) = .empty,
    next_note: u32 = 1,
    next_cookie: u32 = 100,

    fn deinit(self: *Desktop) void {
        for (self.requests.items) |r| self.gpa.free(r.path);
        self.requests.deinit(self.gpa);
    }

    /// The path a request gets: the caller's unique name without ':' and
    /// with '.' as '_', and its handle_token.
    fn requestPath(self: *Desktop, sender: []const u8, token: []const u8) ![]u8 {
        const name = try self.gpa.dupe(u8, sender[1..]);
        defer self.gpa.free(name);
        for (name) |*ch| if (ch.* == '.') {
            ch.* = '_';
        };
        return std.fmt.allocPrint(self.gpa, portal_obj ++ "/request/{s}/{s}", .{ name, token });
    }

    fn track(self: *Desktop, m: *const dbus.Message, token: []const u8, what: []const u8) ![]const u8 {
        const path = try self.requestPath(m.sender.?, if (token.len > 0) token else "anon");
        try self.requests.append(self.gpa, .{ .path = path, .what = what });
        try self.c.writer().put(dbus.ObjectPath{ .path = path });
        try self.c.reply(m);
        return path;
    }

    /// `Response` on a request path, sent to the caller alone as the real
    /// portal does.
    fn respond(self: *Desktop, m: *const dbus.Message, path: []const u8, code: u32, results: anytype) !void {
        const w = self.c.writer();
        try w.put(code);
        try w.beginArray("{sv}");
        try results.write(w);
        try w.endArray();
        var h = dbus.signal(path, request_iface, "Response");
        h.destination = m.sender;
        _ = try self.c.send(h);
        self.forget(path);
    }

    fn forget(self: *Desktop, path: []const u8) void {
        for (self.requests.items, 0..) |r, i| if (std.mem.eql(u8, r.path, path)) {
            self.gpa.free(r.path);
            _ = self.requests.orderedRemove(i);
            return;
        };
    }

    fn find(self: *Desktop, path: []const u8) ?FakeRequest {
        for (self.requests.items) |r| if (std.mem.eql(u8, r.path, path)) return r;
        return null;
    }
};

const NoResults = struct {
    fn write(_: NoResults, _: *dbus.Writer) !void {}
};

const DialogResults = struct {
    uris: []const []const u8,
    filter: ?[]const u8,
    choices: []const [2][]const u8,

    fn write(self: DialogResults, w: *dbus.Writer) !void {
        try w.put(dbus.DictEntry([]const u8, dbus.Variant([]const []const u8)){ .key = "uris", .value = .{ .value = self.uris } });
        if (self.filter) |name| try w.put(dbus.DictEntry([]const u8, dbus.Variant(struct { []const u8, []const struct { u32, []const u8 } })){
            .key = "current_filter",
            .value = .{ .value = .{ name, &.{} } },
        });
        try w.beginDictEntry();
        try w.string("choices");
        try w.beginVariant("a(ss)");
        try w.beginArray("(ss)");
        for (self.choices) |c| try w.put(.{ c[0], c[1] });
        try w.endArray();
        try w.endVariant();
        try w.endDictEntry();
    }
};

extern "c" fn readlink(path: [*:0]const u8, buf: [*]u8, len: usize) isize;

fn desktop(gpa: std.mem.Allocator, ms: u64, opts: DesktopOptions) !void {
    var c = try dbus.Connection.session(gpa, .{});
    defer c.deinit();
    for ([_][]const u8{ portal_dest, "org.freedesktop.ScreenSaver" }) |name| {
        if (try c.requestName(name, .{ .do_not_queue = true }, second) != .primary_owner) return error.NameTaken;
    }
    if (opts.notifications) {
        if (try c.requestName("org.freedesktop.Notifications", .{ .do_not_queue = true }, second) != .primary_owner) return error.NameTaken;
    }
    var d: Desktop = .{ .gpa = gpa, .c = &c, .opts = opts };
    defer d.deinit();
    say("ready {s}", .{c.uniqueName()});
    const deadline = nowNs() + ms * std.time.ns_per_ms;
    while (nowNs() < deadline) {
        _ = try c.wait(deadline -| nowNs());
        while (try c.dispatch()) |m| {
            if (m.kind != .method_call) continue;
            if (try c.handlePeer(&m)) continue;
            desktopCall(&d, &m) catch |err| {
                say("error {s} in {s}", .{ @errorName(err), m.member.? });
                c.replyError(&m, invalid_args, @errorName(err)) catch {};
            };
        }
    }
}

/// Read an `a{sv}` of options into the strings and booleans the fake needs.
const Opts = struct {
    token: []const u8 = "",
    reason: []const u8 = "",
    multiple: bool = false,
    directory: bool = false,
    modal: bool = false,
    filters: usize = 0,
    first_filter: []const u8 = "",
    choices: usize = 0,
    folder: []const u8 = "",
    name: []const u8 = "",
    choice_ids: [4][]const u8 = @splat(""),

    fn read(r: *dbus.Reader) !Opts {
        var o: Opts = .{};
        var dict = try r.array();
        while (dict.more()) {
            var e = try dict.dictEntry();
            const key = try e.string();
            var v = try e.variant();
            if (std.mem.eql(u8, key, "handle_token")) o.token = try v.string();
            if (std.mem.eql(u8, key, "reason")) o.reason = try v.string();
            if (std.mem.eql(u8, key, "multiple")) o.multiple = try v.boolean();
            if (std.mem.eql(u8, key, "directory")) o.directory = try v.boolean();
            if (std.mem.eql(u8, key, "modal")) o.modal = try v.boolean();
            if (std.mem.eql(u8, key, "current_name")) o.name = try v.string();
            if (std.mem.eql(u8, key, "current_folder")) {
                const bytes = try v.byteArray();
                // The portal wants the bytes NUL-terminated.
                if (bytes.len == 0 or bytes[bytes.len - 1] != 0) return error.FolderNotTerminated;
                o.folder = bytes[0 .. bytes.len - 1];
            }
            if (std.mem.eql(u8, key, "filters")) {
                if (!std.mem.eql(u8, v.sig, "a(sa(us))")) return error.BadFilters;
                var list = try v.array();
                while (list.more()) : (o.filters += 1) {
                    var f = try list.structure();
                    const name = try f.string();
                    if (o.filters == 0) o.first_filter = name;
                }
            }
            if (std.mem.eql(u8, key, "choices")) {
                if (!std.mem.eql(u8, v.sig, "a(ssa(ss)s)")) return error.BadChoices;
                var list = try v.array();
                while (list.more()) : (o.choices += 1) {
                    var ch = try list.structure();
                    if (o.choices < o.choice_ids.len) o.choice_ids[o.choices] = try ch.string();
                }
            }
        }
        return o;
    }
};

fn desktopCall(d: *Desktop, m: *const dbus.Message) !void {
    const c = d.c;
    var r = m.reader();
    if (m.isCall("org.freedesktop.portal.FileChooser", "OpenFile") or m.isCall("org.freedesktop.portal.FileChooser", "SaveFile")) {
        const parent = try r.string();
        const title = try r.string();
        const o = try Opts.read(&r);
        say("dialog {s} parent={s} title={s} token={s} multiple={} directory={} modal={} filters={d} choices={d} folder={s} name={s}", .{
            m.member.?, if (parent.len > 0) parent else "-", title, o.token, o.multiple, o.directory, o.modal, o.filters, o.choices, if (o.folder.len > 0) o.folder else "-", if (o.name.len > 0) o.name else "-",
        });
        const path = try d.track(m, o.token, "dialog");
        // The title scripts the answer.
        if (std.mem.eql(u8, title, "hold")) return;
        if (std.mem.eql(u8, title, "deny")) return d.respond(m, path, 1, NoResults{});
        var choices: [4][2][]const u8 = undefined;
        for (0..@min(o.choices, choices.len)) |i| choices[i] = .{ o.choice_ids[i], "picked" };
        return d.respond(m, path, 0, DialogResults{
            .uris = &.{ "file:///tmp/zer0%20portal/one.txt", "file:///tmp/two.txt" },
            .filter = if (o.filters > 0) o.first_filter else null,
            .choices = choices[0..@min(o.choices, choices.len)],
        });
    }
    if (m.isCall("org.freedesktop.portal.OpenURI", "OpenURI")) {
        const parent = try r.string();
        const uri = try r.string();
        const o = try Opts.read(&r);
        say("open-uri {s} parent={s}", .{ uri, if (parent.len > 0) parent else "-" });
        const path = try d.track(m, o.token, "open");
        return d.respond(m, path, if (std.mem.indexOf(u8, uri, "refuse") != null) 2 else 0, NoResults{});
    }
    if (m.isCall("org.freedesktop.portal.OpenURI", "OpenFile") or m.isCall("org.freedesktop.portal.OpenURI", "OpenDirectory")) {
        const parent = try r.string();
        const h = try r.read(dbus.UnixFd);
        const o = try Opts.read(&r);
        // What the descriptor names, as the real portal checks it.
        var link_buf: [64]u8 = undefined;
        const fd = m.fds[h.index];
        const proc = try std.fmt.bufPrintSentinel(&link_buf, "/proc/self/fd/{d}", .{fd}, 0);
        var target: [std.Io.Dir.max_path_bytes]u8 = undefined;
        const n = readlink(proc.ptr, &target, target.len);
        say("open-fd {s} {s} parent={s}", .{ m.member.?, if (n > 0) target[0..@intCast(n)] else "?", if (parent.len > 0) parent else "-" });
        const path = try d.track(m, o.token, "open");
        return d.respond(m, path, 0, NoResults{});
    }
    if (m.isCall("org.freedesktop.portal.Inhibit", "Inhibit")) {
        const parent = try r.string();
        const flags = try r.uint32();
        const o = try Opts.read(&r);
        say("inhibit flags={d} reason={s} parent={s}", .{ flags, o.reason, if (parent.len > 0) parent else "-" });
        if (!d.opts.inhibit) return c.replyError(m, "org.freedesktop.portal.Error.NotAllowed", "inhibiting is off");
        _ = try d.track(m, o.token, "inhibit");
        return;
    }
    if (m.isCall(request_iface, "Close")) {
        const req = d.find(m.path.?) orelse {
            say("close-unknown {s}", .{m.path.?});
            return c.reply(m);
        };
        say("closed {s}", .{req.what});
        d.forget(m.path.?);
        return c.reply(m);
    }
    if (m.isCall("org.freedesktop.ScreenSaver", "Inhibit")) {
        const app = try r.string();
        const reason = try r.string();
        d.next_cookie += 1;
        say("screensaver-inhibit app={s} reason={s} cookie={d}", .{ app, reason, d.next_cookie });
        try c.writer().put(d.next_cookie);
        return c.reply(m);
    }
    if (m.isCall("org.freedesktop.ScreenSaver", "UnInhibit")) {
        say("screensaver-uninhibit cookie={d}", .{try r.uint32()});
        return c.reply(m);
    }
    if (m.isCall("org.freedesktop.Notifications", "GetCapabilities")) {
        say("notify-caps", .{});
        try c.writer().put(@as([]const []const u8, &.{ "actions", "body", "body-markup" }));
        return c.reply(m);
    }
    if (m.isCall("org.freedesktop.Notifications", "Notify")) {
        const a = try r.readArgs(struct { []const u8, u32, []const u8, []const u8, []const u8 });
        var actions = try r.array();
        var first_button: ?[]const u8 = null;
        var count: usize = 0;
        while (actions.more()) : (count += 1) {
            const key = try actions.string();
            _ = try actions.string();
            if (first_button == null and !std.mem.eql(u8, key, "default")) first_button = key;
        }
        const id = d.next_note;
        d.next_note += 1;
        say("notify app={s} summary={s} body={s} actions={d} id={d}", .{ a[0], a[3], a[4], count, id });
        try c.writer().put(id);
        try c.reply(m);
        // A notification with a button is clicked at once.
        if (first_button) |key| {
            var tok_buf: [32]u8 = undefined;
            const tok = try std.fmt.bufPrint(&tok_buf, "token-{d}", .{id});
            _ = try c.sendArgs(dbus.signal("/org/freedesktop/Notifications", "org.freedesktop.Notifications", "ActivationToken"), .{ id, tok });
            _ = try c.sendArgs(dbus.signal("/org/freedesktop/Notifications", "org.freedesktop.Notifications", "ActionInvoked"), .{ id, key });
            _ = try c.sendArgs(dbus.signal("/org/freedesktop/Notifications", "org.freedesktop.Notifications", "NotificationClosed"), .{ id, @as(u32, 2) });
        }
        return;
    }
    if (m.isCall("org.freedesktop.Notifications", "CloseNotification")) {
        const id = try r.uint32();
        say("notify-close id={d}", .{id});
        try c.reply(m);
        _ = try c.sendArgs(dbus.signal("/org/freedesktop/Notifications", "org.freedesktop.Notifications", "NotificationClosed"), .{ id, @as(u32, 3) });
        return;
    }
    if (m.isCall("org.freedesktop.portal.Notification", "AddNotification")) {
        const id = try r.string();
        var dict = try r.array();
        var title: []const u8 = "";
        var button: ?[]const u8 = null;
        while (dict.more()) {
            var e = try dict.dictEntry();
            const key = try e.string();
            var v = try e.variant();
            if (std.mem.eql(u8, key, "title")) title = try v.string();
            if (std.mem.eql(u8, key, "buttons")) {
                var list = try v.array();
                if (list.more()) {
                    var btn = try list.array();
                    while (btn.more()) {
                        var be = try btn.dictEntry();
                        const bk = try be.string();
                        var bv = try be.variant();
                        if (std.mem.eql(u8, bk, "action")) button = try bv.string();
                    }
                }
            }
        }
        say("portal-notify id={s} title={s}", .{ id, title });
        try c.reply(m);
        if (button) |action| {
            const w = c.writer();
            try w.args(.{ id, action });
            try w.beginArray("v");
            try w.beginVariant("a{sv}");
            try w.put(@as([]const dbus.DictEntry([]const u8, dbus.Variant([]const u8)), &.{.{ .key = "activation-token", .value = .{ .value = "portal-token" } }}));
            try w.endVariant();
            try w.endArray();
            _ = try c.send(dbus.signal(portal_obj, "org.freedesktop.portal.Notification", "ActionInvoked"));
        }
        return;
    }
    if (m.isCall("org.freedesktop.portal.Notification", "RemoveNotification")) {
        say("portal-remove id={s}", .{try r.string()});
        return c.reply(m);
    }
    try c.replyError(m, "org.freedesktop.DBus.Error.UnknownMethod", "Unknown method");
}

// ---- the client side: zer0.os against the fake desktop ---------------------

/// Pump until `done` says so or `ms` pass, printing every service event.
fn drive(plat: *os.Platform, ms: u64, ctx: anytype, comptime done: fn (@TypeOf(ctx), os.Event) bool) bool {
    const deadline = nowNs() + ms * std.time.ns_per_ms;
    while (true) {
        while (plat.next()) |ev| {
            printEvent(ev);
            if (done(ctx, ev)) return true;
        }
        const t = nowNs();
        if (t >= deadline) return false;
        plat.pump(deadline - t);
    }
}

fn printEvent(ev: os.Event) void {
    switch (ev.data) {
        .file_dialog => |f| {
            var line: [1024]u8 = undefined;
            var n: usize = 0;
            for (f.paths) |p| n += (std.fmt.bufPrint(line[n..], "{s};", .{p}) catch break).len;
            var ch: [256]u8 = undefined;
            var k: usize = 0;
            for (f.choices) |c| k += (std.fmt.bufPrint(ch[k..], "{s}={s};", .{ c.id, c.value }) catch break).len;
            say("file-dialog request={d} status={s} paths={s} uris={d} filter={?d} choices={s}", .{ f.request, @tagName(f.status), line[0..n], f.uris.len, f.filter, ch[0..k] });
        },
        .open_result => |o| say("open-result request={d} status={s}", .{ o.request, @tagName(o.status) }),
        .notification => |n| say("notification id={d} kind={s} action={s} token={s} reason={s}", .{ n.id, @tagName(n.kind), n.action, n.activation_token orelse "-", @tagName(n.reason) }),
        else => {},
    }
}

fn isRequest(req: u32, ev: os.Event) bool {
    return switch (ev.data) {
        .file_dialog => |f| f.request == req,
        .open_result => |o| o.request == req,
        else => false,
    };
}

const NoteWait = struct { id: u32, closed: bool };

fn noteDone(w: NoteWait, ev: os.Event) bool {
    if (ev.data != .notification or ev.data.notification.id != w.id) return false;
    return !w.closed or ev.data.notification.kind != .activated;
}

fn never(_: void, _: os.Event) bool {
    return false;
}

/// Scenarios (`--what`):
///   dialog        an open dialog with filters, choices and a folder
///   save          a save dialog with a name and a file
///   deny          a dialog the user cancels
///   cancel        a dialog the application closes
///   drop          a dialog open when the bus goes away (the script kills it)
///   open-uri URI  open a link;  open-file PATH, show-folder PATH
///   notify        a notification with a button, then one closed by the app
///   inhibit       hold idle and sleep for a window, then let go
///   parent        print the window's parent handle, then open a dialog for it
fn client(gpa: std.mem.Allocator, ms: u64, what: []const u8, backend: ?os.Backend) !void {
    const plat = try os.Platform.init(.{ .allocator = gpa, .backend = backend orelse .headless, .services = .bus, .app_id = "dev.zer0.probe" });
    defer plat.deinit();
    say("client bus={} backend={s}", .{ plat.system.fd() != null, @tagName(plat.backend()) });
    var words = std.mem.tokenizeScalar(u8, what, ' ');
    const scenario = words.next() orelse return error.MissingScenario;
    const arg = words.rest();
    const filters = [_]os.FileFilter{
        .{ .name = "Text files", .globs = &.{"*.txt"}, .mimes = &.{"text/plain"} },
        .{ .name = "Images", .mimes = &.{"image/*"} },
    };
    const choices = [_]os.FileChoice{
        .{ .id = "encoding", .label = "Encoding", .options = &.{ .{ .id = "utf8", .label = "UTF-8" }, .{ .id = "latin1", .label = "Latin-1" } }, .initial = "utf8" },
        .{ .id = "readonly", .label = "Open read-only", .initial = "false" },
    };
    if (std.mem.eql(u8, scenario, "dialog") or std.mem.eql(u8, scenario, "deny") or std.mem.eql(u8, scenario, "save")) {
        const save = std.mem.eql(u8, scenario, "save");
        const req = plat.showFileDialog(.{
            .kind = if (save) .save else .open,
            .title = if (std.mem.eql(u8, scenario, "deny")) "deny" else "Pick some files",
            .multiple = !save,
            .filters = &filters,
            .current_filter = 1,
            .choices = &choices,
            .folder = "/tmp/zer0 portal",
            .file_name = if (save) "notes.txt" else null,
        });
        _ = drive(plat, ms, req, isRequest);
    } else if (std.mem.eql(u8, scenario, "cancel")) {
        const req = plat.showFileDialog(.{ .title = "hold" });
        // Let the portal make the request, then close it.
        _ = drive(plat, 300, {}, never);
        say("cancel {}", .{plat.cancelRequest(req)});
        _ = drive(plat, ms, req, isRequest);
        _ = drive(plat, 300, {}, never);
    } else if (std.mem.eql(u8, scenario, "drop")) {
        const req = plat.showFileDialog(.{ .title = "hold" });
        _ = drive(plat, 300, {}, never);
        say("waiting", .{});
        _ = drive(plat, ms, req, isRequest);
    } else if (std.mem.eql(u8, scenario, "open-uri")) {
        _ = drive(plat, ms, plat.openUri(arg, null), isRequest);
    } else if (std.mem.eql(u8, scenario, "open-file") or std.mem.eql(u8, scenario, "show-folder")) {
        const how: os.OpenHow = if (scenario[0] == 'o') .open else .show_in_folder;
        _ = drive(plat, ms, plat.openPath(arg, how, null), isRequest);
    } else if (std.mem.eql(u8, scenario, "notify")) {
        const first = plat.notify(.{ .title = "Build finished", .body = "3 < 4 & done", .buttons = &.{.{ .id = "show", .label = "Show" }}, .category = "transfer.complete" });
        _ = drive(plat, ms, NoteWait{ .id = first, .closed = true }, noteDone);
        const quiet = plat.notify(.{ .title = "Quiet one" });
        _ = drive(plat, 300, {}, never);
        plat.closeNotification(quiet);
        _ = drive(plat, ms, NoteWait{ .id = quiet, .closed = true }, noteDone);
    } else if (std.mem.eql(u8, scenario, "inhibit")) {
        const win = try plat.createWindow(.{ .title = "inhibitor", .size = .{ .width = 200, .height = 100 } });
        defer win.destroy();
        _ = drive(plat, 200, {}, never);
        win.setInhibit(.{ .idle = true, .sleep = true }, "watching a film");
        _ = drive(plat, 500, {}, never);
        const held = win.inhibited();
        say("inhibited idle={} sleep={} logout={} native={s}", .{ held.idle, held.sleep, held.logout, @tagName(win.native_idle) });
        win.setInhibit(.{}, "");
        _ = drive(plat, 500, {}, never);
        const after = win.inhibited();
        say("released {}", .{!after.any()});
    } else if (std.mem.eql(u8, scenario, "parent")) {
        const win = try plat.createWindow(.{ .title = "parent", .size = .{ .width = 200, .height = 100 } });
        defer win.destroy();
        _ = drive(plat, 500, {}, never);
        var buf: [128]u8 = undefined;
        say("handle {s}", .{win.parentHandle(&buf)});
        const req = plat.showFileDialog(.{ .parent = win.id, .title = "child" });
        _ = drive(plat, ms, req, isRequest);
        _ = drive(plat, ms, plat.openUri("https://example.org/", win), isRequest);
    } else return error.UnknownScenario;
}
