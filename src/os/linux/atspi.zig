//! Screen-reader bridge: exports zer0's accessibility trees over AT-SPI2,
//! the protocol Orca and other Linux assistive technologies speak.
//!
//! The bridge connects to the accessibility bus (its address comes from
//! `org.a11y.Bus.GetAddress` on the session bus), embeds the application
//! under the registry's desktop with `Socket.Embed`, and from then on
//! answers queries straight from the last tree each window published with
//! `update`: nothing is rebuilt to answer a query, and the UI thread is only
//! involved when a client asks for an action, which arrives as an
//! `.accessibility` event. Each `update` diffs against the previous tree and
//! emits the `org.a11y.atspi.Event.*` signals clients cache from, at most
//! once per published frame.
//!
//! Objects live at `/org/a11y/atspi/accessible/root` (the application),
//! `.../w<window>` (one frame per window) and `.../n<window>_<node id hex>`.
//!
//! Coordinates: AT-SPI wants screen coordinates. Window-relative ones are
//! exact; screen ones add the window position, which X11 reports. Wayland
//! never tells a client where its window is, so there screen coordinates
//! equal window coordinates, the same limitation GTK 4 has.
const std = @import("std");
const os = @import("../root.zig");
const types = @import("../types.zig");
const sys = @import("sys.zig");
const dbus = @import("dbus.zig");
const proto = @import("atspi_proto.zig");

const Interface = proto.Interface;
const Interfaces = proto.Interfaces;

pub const root_path = "/org/a11y/atspi/accessible/root";
const null_path = "/org/a11y/atspi/null";
const cache_path = "/org/a11y/atspi/cache";
const path_prefix = "/org/a11y/atspi/accessible/";
const registry_name = "org.a11y.atspi.Registry";
const props_iface = "org.freedesktop.DBus.Properties";
const event_object = "org.a11y.atspi.Event.Object";
const error_unknown_method = "org.freedesktop.DBus.Error.UnknownMethod";
const error_unknown_object = "org.freedesktop.DBus.Error.UnknownObject";
const error_invalid_args = "org.freedesktop.DBus.Error.InvalidArgs";
const startup_timeout_ns = 500 * std.time.ns_per_ms;
const none: u32 = std.math.maxInt(u32);

/// AT-SPI coordinate types.
const Coords = enum(u32) { screen = 0, window = 1, parent = 2, _ };

pub const Bridge = struct {
    platform: *os.Platform,
    allocator: std.mem.Allocator,
    bus: dbus.Connection,
    windows: std.ArrayList(*Win) = .empty,
    /// The registry's desktop, our root's parent; set from `Embed`'s reply.
    desktop_name: Buf = .init(registry_name),
    desktop_path: Buf = .init(root_path),
    embed_serial: u32 = 0,
    /// Assigned by the registry through `Properties.Set`.
    app_id: i32 = 0,
    screen_reader: bool = false,
    /// The connection failed; the platform drops the bridge after `service`.
    broken: bool = false,
    scratch_last: std.ArrayList(u32) = .empty,
    scratch_reordered: std.DynamicBitSetUnmanaged = .{},

    /// Connect to the accessibility bus and embed under the registry. Errors
    /// mean there is no accessibility bus; the platform then runs without.
    pub fn connect(platform: *os.Platform) !*Bridge {
        var session = try dbus.Connection.session(platform.allocator, .{ .timeout_ns = startup_timeout_ns });
        defer session.deinit();
        // Ask for the address and the screen reader flag in one round trip.
        const status = try session.sendArgs(dbus.methodCall("org.a11y.Bus", "/org/a11y/bus", props_iface, "Get"), .{ "org.a11y.Status", "ScreenReaderEnabled" });
        var addr_buf: [512]u8 = undefined;
        const address = if (sys.env("AT_SPI_BUS_ADDRESS")) |a| a else blk: {
            const reply = try session.call(dbus.methodCall("org.a11y.Bus", "/org/a11y/bus", "org.a11y.Bus", "GetAddress"), startup_timeout_ns);
            if (reply.kind != .method_return) return error.NoBus;
            var r = reply.reader();
            const a = try r.string();
            if (a.len > addr_buf.len) return error.NoBus;
            @memcpy(addr_buf[0..a.len], a);
            break :blk addr_buf[0..a.len];
        };
        var screen_reader = false;
        if (session.waitReply(status, startup_timeout_ns)) |reply| {
            var r = reply.reader();
            if (reply.kind == .method_return) if (r.variant()) |v| {
                var vv = v;
                screen_reader = vv.boolean() catch false;
            } else |_| {};
        } else |_| {}
        const self = try fromConnection(platform, try dbus.Connection.open(platform.allocator, address, .{ .timeout_ns = startup_timeout_ns }));
        errdefer self.deinit();
        self.screen_reader = screen_reader;
        // Not a blocking call: the registry calls back into us (Application.Id)
        // before it replies, so the reply is handled in `service`.
        try writeRef(self.bus.writer(), self.bus.uniqueName(), root_path);
        self.embed_serial = try self.bus.send(dbus.methodCall(registry_name, root_path, "org.a11y.atspi.Socket", "Embed"));
        return self;
    }

    /// A bridge over an established connection (tests use a peer-to-peer pair).
    pub fn fromConnection(platform: *os.Platform, conn: dbus.Connection) !*Bridge {
        var c = conn;
        errdefer c.deinit();
        const self = try platform.allocator.create(Bridge);
        self.* = .{ .platform = platform, .allocator = platform.allocator, .bus = conn };
        return self;
    }

    pub fn deinit(self: *Bridge) void {
        for (self.windows.items) |w| w.destroy(self.allocator);
        self.windows.deinit(self.allocator);
        self.scratch_last.deinit(self.allocator);
        self.scratch_reordered.deinit(self.allocator);
        self.bus.deinit();
        const a = self.allocator;
        a.destroy(self);
    }

    /// True when the desktop reports a running screen reader. The tree is
    /// served to any client that asks either way.
    pub fn screenReaderEnabled(self: *const Bridge) bool {
        return self.screen_reader;
    }

    pub fn fd(self: *const Bridge) sys.fd_t {
        return self.bus.fd();
    }

    pub fn wantsWrite(self: *const Bridge) bool {
        return self.bus.wantsWrite();
    }

    /// Flush output and answer every query that has arrived.
    pub fn service(self: *Bridge) void {
        while (true) {
            const m = (self.bus.dispatch() catch {
                self.broken = true;
                return;
            }) orelse return;
            self.handle(&m) catch |err| switch (err) {
                error.Disconnected => {
                    self.broken = true;
                    return;
                },
                else => {},
            };
        }
    }

    // ---- publishing ------------------------------------------------------

    /// Publish `window`'s tree. `nodes` follow `types.AccessNode`'s order
    /// rules and are copied; `snapshot` is echoed in action requests.
    pub fn update(self: *Bridge, window: *os.Window, title: []const u8, snapshot: u64, nodes: []const types.AccessNode) !void {
        const win, const is_new = blk: {
            for (self.windows.items) |w| if (w.id == window.id) break :blk .{ w, false };
            const w = try self.allocator.create(Win);
            w.* = .{ .id = window.id, .cur = .init(self.allocator), .spare = .init(self.allocator) };
            errdefer w.destroy(self.allocator);
            try self.windows.append(self.allocator, w);
            break :blk .{ w, true };
        };
        win.snapshot = snapshot;
        if (!std.mem.eql(u8, win.title.items, title)) {
            win.title.clearRetainingCapacity();
            try win.title.appendSlice(self.allocator, title);
            if (!is_new) {
                var p: PathBuf = undefined;
                self.emit(win.path(&p), event_object, "PropertyChange", "accessible-name", 0, 0, .{ .str = title });
            }
        }
        try win.spare.build(nodes);
        std.mem.swap(Tree, &win.cur, &win.spare);
        if (is_new) {
            var p: PathBuf = undefined;
            self.emit(root_path, event_object, "ChildrenChanged", "add", @intCast(self.windows.items.len - 1), 0, .{ .ref = win.path(&p) });
            self.emit(win.path(&p), "org.a11y.atspi.Event.Window", "Create", "", 0, 0, .{ .str = title });
            if (window.state.focused) self.windowFocus(window.id, true);
        } else self.emitChanges(win, &win.spare, &win.cur);
    }

    /// Report the focused window as active (Window:Activate and
    /// `state-changed:active`). The platform calls this on `.focus`.
    pub fn windowFocus(self: *Bridge, id: types.WindowId, focused: bool) void {
        const win = self.findWin(id) orelse return;
        if (win.active == focused) return;
        win.active = focused;
        var p: PathBuf = undefined;
        const path = win.path(&p);
        self.emit(path, event_object, "StateChanged", "active", @intFromBool(focused), 0, .{ .int = 0 });
        self.emit(path, "org.a11y.atspi.Event.Window", if (focused) "Activate" else "Deactivate", "", 0, 0, .{ .str = win.title.items });
        if (focused) if (win.cur.focused()) |i| self.emitFocus(win, i);
    }

    /// Forget a window that is going away.
    pub fn removeWindow(self: *Bridge, id: types.WindowId) void {
        for (self.windows.items, 0..) |w, i| if (w.id == id) {
            var p: PathBuf = undefined;
            self.emit(w.path(&p), "org.a11y.atspi.Event.Window", "Destroy", "", 0, 0, .{ .str = w.title.items });
            self.emit(root_path, event_object, "ChildrenChanged", "remove", @intCast(i), 0, .{ .ref = w.path(&p) });
            _ = self.windows.orderedRemove(i);
            w.destroy(self.allocator);
            return;
        };
    }

    fn findWin(self: *Bridge, id: types.WindowId) ?*Win {
        for (self.windows.items) |w| if (w.id == id) return w;
        return null;
    }

    /// Signals for the differences between two trees of one window.
    ///
    /// Clients such as libatspi cache children lists and state sets and keep
    /// them current from these events alone, so structure changes are sent
    /// in an order that replays exactly: every removal first (clients drop a
    /// child by identity), then every addition in pre-order at its final
    /// index. A parent whose surviving children changed order has all of
    /// them removed and added again.
    fn emitChanges(self: *Bridge, win: *Win, old: *const Tree, new: *const Tree) void {
        var p: PathBuf = undefined;
        var q: PathBuf = undefined;
        const reordered = self.findReordered(old, new) orelse return self.emitWholeTree(win, new);
        var budget: u32 = max_structural_events;
        for (old.nodes.items, 0..) |*n, i| {
            const parent = old.links.items[i].parent;
            const parent_id = if (parent == none) 0 else old.nodes.items[parent].id;
            const new_parent: ?u32 = if (parent == none) null else new.find(parent_id);
            if (parent != none and new_parent == null) continue; // the parent's removal covers it
            const moved = if (new.find(n.id)) |ni| new.parentId(ni) != parent_id or reordered.isSet(if (new_parent) |np| np + 1 else 0) else true;
            if (!moved) continue;
            if (budget == 0) break;
            budget -= 1;
            const parent_path = if (parent == none) win.path(&q) else win.nodePath(&q, parent_id);
            self.emit(parent_path, event_object, "ChildrenChanged", "remove", @intCast(old.links.items[i].index), 0, .{ .ref = win.nodePath(&p, n.id) });
        }
        var focus: ?u32 = null;
        for (new.nodes.items, 0..) |*n, i_usize| {
            const i: u32 = @intCast(i_usize);
            const link = new.links.items[i];
            const parent_id = new.parentId(i);
            const path = win.nodePath(&p, n.id);
            const old_i = old.find(n.id);
            const fresh = old_i == null or old.parentId(old_i.?) != parent_id or reordered.isSet(if (link.parent == none) 0 else link.parent + 1);
            if (fresh) {
                if (n.states.focused) focus = i;
                if (link.parent != none and old.find(parent_id) == null) continue; // inside an added subtree
                if (budget == 0) continue;
                budget -= 1;
                const parent_path = if (link.parent == none) win.path(&q) else win.nodePath(&q, parent_id);
                self.emit(parent_path, event_object, "ChildrenChanged", "add", @intCast(link.index), 0, .{ .ref = path });
                if (old_i == null) continue;
            }
            const o = &old.nodes.items[old_i.?];
            if (proto.roleOf(o) != proto.roleOf(n)) self.emit(path, event_object, "PropertyChange", "accessible-role", 0, 0, .{ .uint = @backingInt(proto.roleOf(n)) });
            if (!std.mem.eql(u8, o.name, n.name)) self.emit(path, event_object, "PropertyChange", "accessible-name", 0, 0, .{ .str = n.name });
            if (!std.mem.eql(u8, o.description, n.description)) self.emit(path, event_object, "PropertyChange", "accessible-description", 0, 0, .{ .str = n.description });
            if (n.value) |v| if (o.value == null or o.value.?.current != v.current) {
                self.emit(path, event_object, "PropertyChange", "accessible-value", 0, 0, .{ .dbl = v.current });
            };
            const so = proto.statesOf(o);
            const sn = proto.statesOf(n);
            // Every changed state is announced: clients patch cached state sets with these.
            if (so.bits != sn.bits) for (std.enums.values(proto.State)) |st| {
                if (st == .focused or so.has(st) == sn.has(st)) continue;
                self.emit(path, event_object, "StateChanged", proto.stateName(st), @intFromBool(sn.has(st)), 0, .{ .int = 0 });
            };
            if (n.states.focused and !o.states.focused) focus = i;
            if (!n.states.focused and o.states.focused) self.emit(path, event_object, "StateChanged", "focused", 0, 0, .{ .int = 0 });
            if (n.active_descendant != o.active_descendant and n.active_descendant != 0 and new.find(n.active_descendant) != null) {
                self.emit(path, event_object, "ActiveDescendantChanged", "", 0, 0, .{ .ref = win.nodePath(&q, n.active_descendant) });
            }
            if (n.text) |t| self.emitTextChanges(path, if (o.text) |ot| ot else .{ .content = "" }, t, n.role == .text_input);
        }
        if (focus) |i| self.emitFocus(win, i);
    }

    /// Parents (by new index + 1; 0 is the window) whose surviving children
    /// are no longer in their old relative order. Null when out of memory.
    fn findReordered(self: *Bridge, old: *const Tree, new: *const Tree) ?*std.DynamicBitSetUnmanaged {
        const n = new.nodes.items.len + 1;
        self.scratch_last.resize(self.allocator, n) catch return null;
        @memset(self.scratch_last.items, none);
        self.scratch_reordered.resize(self.allocator, n, false) catch return null;
        self.scratch_reordered.unsetAll();
        for (new.links.items, 0..) |link, i| {
            const oi = old.find(new.nodes.items[i].id) orelse continue;
            if (old.parentId(oi) != new.parentId(@intCast(i))) continue;
            const slot = if (link.parent == none) 0 else link.parent + 1;
            const old_index = old.links.items[oi].index;
            const last = &self.scratch_last.items[slot];
            if (last.* != none and old_index < last.*) self.scratch_reordered.set(slot);
            last.* = old_index;
        }
        return &self.scratch_reordered;
    }

    /// Fallback when diffing is impossible: tell clients the window's
    /// children were replaced.
    fn emitWholeTree(self: *Bridge, win: *Win, new: *const Tree) void {
        var p: PathBuf = undefined;
        var q: PathBuf = undefined;
        for (new.kids.items[0..new.top_count], 0..) |c, i| {
            self.emit(win.path(&q), event_object, "ChildrenChanged", "add", @intCast(i), 0, .{ .ref = win.nodePath(&p, new.nodes.items[c].id) });
        }
    }

    fn emitTextChanges(self: *Bridge, path: []const u8, old: types.AccessText, new: types.AccessText, editable: bool) void {
        if (proto.textEdit(old.content, new.content)) |e| {
            if (e.removed > 0) self.emit(path, event_object, "TextChanged", "delete", @intCast(e.start), @intCast(e.removed), .{ .str = proto.slice(old.content, @intCast(e.start), @intCast(e.start + e.removed)) });
            if (e.inserted > 0) self.emit(path, event_object, "TextChanged", "insert", @intCast(e.start), @intCast(e.inserted), .{ .str = proto.slice(new.content, @intCast(e.start), @intCast(e.start + e.inserted)) });
        }
        // Labels have no caret to report.
        if (!editable) return;
        const old_caret = proto.charOffset(old.content, old.caret);
        const caret = proto.charOffset(new.content, new.caret);
        if (caret != old_caret or !std.mem.eql(u8, old.content, new.content)) {
            self.emit(path, event_object, "TextCaretMoved", "", @intCast(caret), 0, .{ .int = 0 });
        }
        const had = old.selection_start != old.selection_end;
        const has = new.selection_start != new.selection_end;
        if ((had or has) and (old.selection_start != new.selection_start or old.selection_end != new.selection_end)) {
            self.emit(path, event_object, "TextSelectionChanged", "", 0, 0, .{ .int = 0 });
        }
    }

    /// `state-changed:focused` plus the legacy `focus:` event Orca also uses.
    fn emitFocus(self: *Bridge, win: *Win, i: u32) void {
        if (!win.active) return;
        var p: PathBuf = undefined;
        const path = win.nodePath(&p, win.cur.nodes.items[i].id);
        self.emit(path, event_object, "StateChanged", "focused", 1, 0, .{ .int = 0 });
        self.emit(path, "org.a11y.atspi.Event.Focus", "Focus", "", 0, 0, .{ .int = 0 });
    }

    const Any = union(enum) { int: i32, uint: u32, str: []const u8, dbl: f64, ref: []const u8 };

    /// Broadcast one `siiva{sv}` AT-SPI event. Events are best effort: a
    /// full output buffer drops them rather than stalling the UI.
    fn emit(self: *Bridge, path: []const u8, iface: []const u8, member: []const u8, detail: []const u8, d1: i32, d2: i32, any: Any) void {
        self.emitOrFail(path, iface, member, detail, d1, d2, any) catch |err| {
            if (err == error.Disconnected) self.broken = true;
        };
    }

    fn emitOrFail(self: *Bridge, path: []const u8, iface: []const u8, member: []const u8, detail: []const u8, d1: i32, d2: i32, any: Any) dbus.Error!void {
        const w = self.bus.writer();
        try w.string(detail);
        try w.int32(d1);
        try w.int32(d2);
        switch (any) {
            .int => |v| {
                try w.beginVariant("i");
                try w.int32(v);
            },
            .uint => |v| {
                try w.beginVariant("u");
                try w.uint32(v);
            },
            .str => |v| {
                try w.beginVariant("s");
                try w.string(validUtf8(v));
            },
            .dbl => |v| {
                try w.beginVariant("d");
                try w.double(v);
            },
            .ref => |v| {
                try w.beginVariant("(so)");
                try writeRef(w, self.bus.uniqueName(), v);
            },
        }
        try w.endVariant();
        try w.beginArray("{sv}");
        try w.endArray();
        _ = try self.bus.send(dbus.signal(path, iface, member));
    }

    // ---- queries ---------------------------------------------------------

    const Target = union(enum) {
        root,
        window: *Win,
        node: struct { win: *Win, i: u32 },

        fn interfaces(t: Target) Interfaces {
            var s: Interfaces = .initMany(&.{.accessible});
            switch (t) {
                .root => s.insert(.application),
                .window => s.insert(.component),
                .node => |n| {
                    const node = &n.win.cur.nodes.items[n.i];
                    s.insert(.component);
                    if (node.states.actionable) s.insert(.action);
                    if (node.value != null) s.insert(.value);
                    if (node.text != null) s.insert(.text);
                },
            }
            return s;
        }
    };

    fn resolve(self: *Bridge, path: []const u8) ?Target {
        if (std.mem.eql(u8, path, root_path)) return .root;
        if (!std.mem.startsWith(u8, path, path_prefix)) return null;
        const rest = path[path_prefix.len..];
        if (rest.len < 2) return null;
        if (rest[0] == 'w') {
            const id = std.fmt.parseInt(u32, rest[1..], 10) catch return null;
            const win = self.findWin(@fromBackingInt(id)) orelse return null;
            return .{ .window = win };
        }
        if (rest[0] != 'n') return null;
        const sep = std.mem.indexOfScalar(u8, rest, '_') orelse return null;
        const wid = std.fmt.parseInt(u32, rest[1..sep], 10) catch return null;
        const nid = std.fmt.parseInt(u64, rest[sep + 1 ..], 16) catch return null;
        const win = self.findWin(@fromBackingInt(wid)) orelse return null;
        const i = win.cur.find(nid) orelse return null;
        return .{ .node = .{ .win = win, .i = i } };
    }

    fn handle(self: *Bridge, m: *const dbus.Message) dbus.Error!void {
        if (self.embed_serial != 0 and m.isReplyTo(self.embed_serial)) {
            self.embed_serial = 0;
            if (m.kind != .method_return) return;
            var r = m.reader();
            var s = try r.structure();
            self.desktop_name = .init(try s.string());
            self.desktop_path = .init(try s.objectPath());
            return;
        }
        if (m.kind != .method_call) return;
        if (try self.bus.handlePeer(m)) return;
        const path = m.path orelse return;
        const member = m.member.?;
        const iface = m.interface orelse "";
        if (std.mem.eql(u8, path, cache_path)) {
            if (std.mem.eql(u8, member, "GetItems")) return self.cacheItems(m);
            if (std.mem.eql(u8, member, "Introspect")) {
                try self.bus.writer().string(proto.xml_header ++ proto.cache_xml ++ proto.xml_footer);
                return self.bus.reply(m);
            }
            return self.bus.replyError(m, error_unknown_method, member);
        }
        if (std.mem.eql(u8, iface, "org.freedesktop.DBus.Introspectable")) {
            if (!std.mem.eql(u8, member, "Introspect")) return self.bus.replyError(m, error_unknown_method, member);
            return self.introspect(m, self.resolve(path));
        }
        const target = self.resolve(path) orelse return self.bus.replyError(m, error_unknown_object, path);
        if (std.mem.eql(u8, iface, props_iface)) return self.properties(m, target, member);
        const ifaces = target.interfaces();
        if (Interface.fromName(iface)) |i| {
            if (ifaces.contains(i) and try self.call(m, target, i, member)) return;
        } else if (iface.len == 0) {
            var it = ifaces.iterator();
            while (it.next()) |i| if (try self.call(m, target, i, member)) return;
        }
        return self.bus.replyError(m, error_unknown_method, member);
    }

    /// `Cache.GetItems`: every object at once, so a client's first look at
    /// the application costs one round trip. Parents precede children.
    fn cacheItems(self: *Bridge, m: *const dbus.Message) dbus.Error!void {
        const w = self.bus.writer();
        try w.beginArray("((so)(so)(so)iiassusau)");
        try self.writeCacheItem(w, .root);
        for (self.windows.items) |win| {
            try self.writeCacheItem(w, .{ .window = win });
            for (0..win.cur.nodes.items.len) |i| try self.writeCacheItem(w, .{ .node = .{ .win = win, .i = @intCast(i) } });
        }
        try w.endArray();
        return self.bus.reply(m);
    }

    fn writeCacheItem(self: *Bridge, w: *dbus.Writer, t: Target) dbus.Error!void {
        var p: PathBuf = undefined;
        try w.beginStruct();
        try writeRef(w, self.bus.uniqueName(), self.pathOf(t, &p));
        try writeRef(w, self.bus.uniqueName(), root_path);
        try self.writeParent(w, t);
        try w.int32(self.indexInParent(t));
        try w.int32(@intCast(self.childCount(t)));
        try w.beginArray("s");
        var it = t.interfaces().iterator();
        while (it.next()) |i| try w.string(i.dbusName());
        try w.endArray();
        try w.string(self.nameOf(t));
        try w.uint32(@backingInt(roleOf(t)));
        try w.string(if (t == .node) validUtf8(t.node.win.cur.nodes.items[t.node.i].description) else "");
        try w.put(&self.statesOf(t).words());
        try w.endStruct();
    }

    fn introspect(self: *Bridge, m: *const dbus.Message, target: ?Target) dbus.Error!void {
        var xml: std.ArrayList(u8) = .empty;
        defer xml.deinit(self.allocator);
        try xml.appendSlice(self.allocator, proto.xml_header);
        if (target) |t| {
            var it = t.interfaces().iterator();
            while (it.next()) |i| try xml.appendSlice(self.allocator, i.xml());
        }
        try xml.appendSlice(self.allocator, proto.xml_footer);
        try self.bus.writer().string(xml.items);
        return self.bus.reply(m);
    }

    fn properties(self: *Bridge, m: *const dbus.Message, target: Target, member: []const u8) dbus.Error!void {
        var r = m.reader();
        const iface_name = r.string() catch return self.bus.replyError(m, error_invalid_args, "interface name expected");
        const iface = Interface.fromName(iface_name);
        const known = iface != null and target.interfaces().contains(iface.?);
        if (std.mem.eql(u8, member, "GetAll")) {
            const w = self.bus.writer();
            try w.beginArray("{sv}");
            if (known) for (propertyNames(iface.?)) |name| {
                try w.beginDictEntry();
                try w.string(name);
                _ = try self.writeProperty(w, target, iface.?, name);
                try w.endDictEntry();
            };
            try w.endArray();
            return self.bus.reply(m);
        }
        const name = r.string() catch return self.bus.replyError(m, error_invalid_args, "property name expected");
        if (std.mem.eql(u8, member, "Get")) {
            if (known and try self.writeProperty(self.bus.writer(), target, iface.?, name)) return self.bus.reply(m);
            return self.bus.replyError(m, error_invalid_args, name);
        }
        if (std.mem.eql(u8, member, "Set") and known) {
            var v = r.variant() catch return self.bus.replyError(m, error_invalid_args, "value expected");
            if (iface.? == .application and std.mem.eql(u8, name, "Id")) {
                self.app_id = v.int32() catch return self.bus.replyError(m, error_invalid_args, "Id is an int32");
                self.bus.writer().reset();
                return self.bus.reply(m);
            }
            if (iface.? == .value and std.mem.eql(u8, name, "CurrentValue") and target == .node) {
                const x = v.double() catch return self.bus.replyError(m, error_invalid_args, "CurrentValue is a double");
                const n = target.node;
                const val = n.win.cur.nodes.items[n.i].value.?;
                self.request(n.win, n.i, .{ .set_value = std.math.clamp(x, val.min, val.max) });
                self.bus.writer().reset();
                return self.bus.reply(m);
            }
        }
        return self.bus.replyError(m, error_invalid_args, name);
    }

    fn propertyNames(iface: Interface) []const []const u8 {
        return switch (iface) {
            .accessible => &.{ "Name", "Description", "Parent", "ChildCount", "Locale", "AccessibleId", "HelpText" },
            .application => &.{ "ToolkitName", "Version", "AtspiVersion", "Id" },
            .action => &.{"NActions"},
            .value => &.{ "MinimumValue", "MaximumValue", "MinimumIncrement", "CurrentValue", "Text" },
            .text => &.{ "CharacterCount", "CaretOffset" },
            .component => &.{},
        };
    }

    /// Write one property as a variant; false when `target` has no such one.
    fn writeProperty(self: *Bridge, w: *dbus.Writer, target: Target, iface: Interface, name: []const u8) dbus.Error!bool {
        const eq = struct {
            fn f(a: []const u8, b: []const u8) bool {
                return std.mem.eql(u8, a, b);
            }
        }.f;
        const node: ?*const types.AccessNode = if (target == .node) &target.node.win.cur.nodes.items[target.node.i] else null;
        switch (iface) {
            .accessible => {
                if (eq(name, "Name")) return putVariant(w, "s", self.nameOf(target));
                if (eq(name, "Description")) return putVariant(w, "s", if (node) |n| validUtf8(n.description) else "");
                if (eq(name, "ChildCount")) return putVariant(w, "i", @as(i32, @intCast(self.childCount(target))));
                if (eq(name, "Locale")) return putVariant(w, "s", locale());
                if (eq(name, "HelpText")) return putVariant(w, "s", "");
                if (eq(name, "AccessibleId")) {
                    var p: PathBuf = undefined;
                    return putVariant(w, "s", self.pathOf(target, &p)[path_prefix.len..]);
                }
                if (eq(name, "Parent")) {
                    try w.beginVariant("(so)");
                    try self.writeParent(w, target);
                    try w.endVariant();
                    return true;
                }
            },
            .application => {
                if (eq(name, "ToolkitName")) return putVariant(w, "s", "zer0");
                if (eq(name, "Version")) return putVariant(w, "s", "0.1");
                if (eq(name, "AtspiVersion")) return putVariant(w, "s", "2.1");
                if (eq(name, "Id")) return putVariant(w, "i", self.app_id);
            },
            .action => if (eq(name, "NActions")) return putVariant(w, "i", @as(i32, 1)),
            .value => if (node) |n| {
                const v = n.value.?;
                if (eq(name, "MinimumValue")) return putVariant(w, "d", v.min);
                if (eq(name, "MaximumValue")) return putVariant(w, "d", v.max);
                if (eq(name, "MinimumIncrement")) return putVariant(w, "d", v.step);
                if (eq(name, "CurrentValue")) return putVariant(w, "d", v.current);
                if (eq(name, "Text")) return putVariant(w, "s", if (n.text) |t| validUtf8(t.content) else "");
            },
            .text => if (node) |n| {
                const t = n.text.?;
                if (eq(name, "CharacterCount")) return putVariant(w, "i", @as(i32, @intCast(proto.charCount(t.content))));
                if (eq(name, "CaretOffset")) return putVariant(w, "i", @as(i32, @intCast(proto.charOffset(t.content, t.caret))));
            },
            .component => {},
        }
        return false;
    }

    fn putVariant(w: *dbus.Writer, comptime sig: []const u8, value: anytype) dbus.Error!bool {
        try w.beginVariant(sig);
        try w.put(value);
        try w.endVariant();
        return true;
    }

    /// Answer a method of `iface`; false when it has no such member.
    fn call(self: *Bridge, m: *const dbus.Message, target: Target, iface: Interface, member: []const u8) dbus.Error!bool {
        return switch (iface) {
            .accessible => self.callAccessible(m, target, member),
            .application => self.callApplication(m, member),
            .component => self.callComponent(m, target, member),
            .action => self.callAction(m, target.node.win, target.node.i, member),
            .value => false,
            .text => self.callText(m, target.node.win, target.node.i, member),
        };
    }

    fn callAccessible(self: *Bridge, m: *const dbus.Message, target: Target, member: []const u8) dbus.Error!bool {
        const eq = std.mem.eql;
        const w = self.bus.writer();
        var r = m.reader();
        var p: PathBuf = undefined;
        if (eq(u8, member, "GetChildren")) {
            try w.beginArray("(so)");
            var i: u32 = 0;
            const count = self.childCount(target);
            while (i < count) : (i += 1) try writeRef(w, self.bus.uniqueName(), self.childPath(target, i, &p).?);
            try w.endArray();
        } else if (eq(u8, member, "GetChildAtIndex")) {
            const i = r.int32() catch return self.badArgs(m);
            const child = if (i >= 0) self.childPath(target, @intCast(i), &p) else null;
            try writeRef(w, if (child != null) self.bus.uniqueName() else "", child orelse null_path);
        } else if (eq(u8, member, "GetIndexInParent")) {
            try w.int32(self.indexInParent(target));
        } else if (eq(u8, member, "GetRelationSet")) {
            try w.beginArray("(ua(so))");
            try w.endArray();
        } else if (eq(u8, member, "GetRole")) {
            try w.uint32(@backingInt(roleOf(target)));
        } else if (eq(u8, member, "GetRoleName") or eq(u8, member, "GetLocalizedRoleName")) {
            try w.string(roleOf(target).name());
        } else if (eq(u8, member, "GetState")) {
            try w.put(&self.statesOf(target).words());
        } else if (eq(u8, member, "GetAttributes")) {
            try self.writeAttributes(w, target);
        } else if (eq(u8, member, "GetApplication")) {
            try writeRef(w, self.bus.uniqueName(), root_path);
        } else if (eq(u8, member, "GetInterfaces")) {
            try w.beginArray("s");
            var it = target.interfaces().iterator();
            while (it.next()) |i| try w.string(i.dbusName());
            try w.endArray();
        } else return false;
        try self.bus.reply(m);
        return true;
    }

    fn callApplication(self: *Bridge, m: *const dbus.Message, member: []const u8) dbus.Error!bool {
        if (std.mem.eql(u8, member, "GetLocale")) {
            try self.bus.writer().string(locale());
        } else if (std.mem.eql(u8, member, "RegisterEventListener") or std.mem.eql(u8, member, "DeregisterEventListener")) {
            self.bus.writer().reset();
        } else return false;
        try self.bus.reply(m);
        return true;
    }

    fn callComponent(self: *Bridge, m: *const dbus.Message, target: Target, member: []const u8) dbus.Error!bool {
        const eq = std.mem.eql;
        const w = self.bus.writer();
        var r = m.reader();
        if (eq(u8, member, "GetExtents")) {
            const coords: Coords = @fromBackingInt(r.uint32() catch return self.badArgs(m));
            try writeRect(w, self.extents(target, coords));
        } else if (eq(u8, member, "GetPosition")) {
            const coords: Coords = @fromBackingInt(r.uint32() catch return self.badArgs(m));
            const e = self.extents(target, coords);
            try w.int32(e[0]);
            try w.int32(e[1]);
        } else if (eq(u8, member, "GetSize")) {
            const e = self.extents(target, .window);
            try w.int32(e[2]);
            try w.int32(e[3]);
        } else if (eq(u8, member, "Contains") or eq(u8, member, "GetAccessibleAtPoint")) {
            const pt = r.readArgs(struct { i32, i32, u32 }) catch return self.badArgs(m);
            const local = self.toWindow(target, pt[0], pt[1], @fromBackingInt(pt[2]));
            if (eq(u8, member, "Contains")) {
                const e = self.extents(target, .window);
                try w.boolean(local[0] >= e[0] and local[1] >= e[1] and local[0] < e[0] + e[2] and local[1] < e[1] + e[3]);
            } else {
                var p: PathBuf = undefined;
                const hit = self.hitTest(target, local[0], local[1], &p);
                try writeRef(w, if (hit != null) self.bus.uniqueName() else "", hit orelse null_path);
            }
        } else if (eq(u8, member, "GetLayer")) {
            // ATSPI_LAYER_WINDOW for frames, ATSPI_LAYER_WIDGET for controls.
            try w.uint32(if (target == .node) 3 else 7);
        } else if (eq(u8, member, "GetMDIZOrder")) {
            try w.int16(0);
        } else if (eq(u8, member, "GetAlpha")) {
            try w.double(1);
        } else if (eq(u8, member, "GrabFocus")) {
            const ok = target == .node and target.node.win.cur.nodes.items[target.node.i].states.focusable;
            if (ok) self.request(target.node.win, target.node.i, .focus);
            try w.boolean(ok);
        } else if (eq(u8, member, "ScrollTo") or eq(u8, member, "ScrollToPoint")) {
            try w.boolean(false);
        } else return false;
        try self.bus.reply(m);
        return true;
    }

    fn callAction(self: *Bridge, m: *const dbus.Message, win: *Win, i: u32, member: []const u8) dbus.Error!bool {
        const eq = std.mem.eql;
        const n = &win.cur.nodes.items[i];
        const w = self.bus.writer();
        var r = m.reader();
        if (eq(u8, member, "GetNActions")) {
            try w.int32(1);
            try self.bus.reply(m);
            return true;
        }
        if (eq(u8, member, "GetActions")) {
            try w.beginArray("(sss)");
            try w.put(.{ proto.actionName(n), "", "" });
            try w.endArray();
            try self.bus.reply(m);
            return true;
        }
        const is_name = eq(u8, member, "GetName") or eq(u8, member, "GetLocalizedName");
        const known = is_name or eq(u8, member, "GetDescription") or eq(u8, member, "GetKeyBinding") or eq(u8, member, "DoAction");
        if (!known) return false;
        const index = r.int32() catch return self.badArgs(m);
        if (index != 0) {
            try self.bus.replyError(m, error_invalid_args, "zer0 nodes have one action");
            return true;
        }
        if (is_name) {
            try w.string(proto.actionName(n));
        } else if (eq(u8, member, "DoAction")) {
            const ok = !n.states.disabled;
            if (ok) self.request(win, i, .activate);
            try w.boolean(ok);
        } else try w.string("");
        try self.bus.reply(m);
        return true;
    }

    fn callText(self: *Bridge, m: *const dbus.Message, win: *Win, i: u32, member: []const u8) dbus.Error!bool {
        const eq = std.mem.eql;
        const n = &win.cur.nodes.items[i];
        const t = n.text.?;
        const s = t.content;
        const w = self.bus.writer();
        var r = m.reader();
        if (eq(u8, member, "GetText")) {
            const a = r.readArgs(struct { i32, i32 }) catch return self.badArgs(m);
            try w.string(validUtf8(proto.slice(s, a[0], a[1])));
        } else if (eq(u8, member, "GetCaretOffset")) {
            try w.int32(@intCast(proto.charOffset(s, t.caret)));
        } else if (eq(u8, member, "SetCaretOffset")) {
            try w.boolean(false);
        } else if (eq(u8, member, "GetCharacterAtOffset")) {
            const o = r.int32() catch return self.badArgs(m);
            try w.int32(@intCast(proto.charAt(s, o)));
        } else if (eq(u8, member, "GetStringAtOffset") or eq(u8, member, "GetTextAtOffset")) {
            const a = r.readArgs(struct { i32, u32 }) catch return self.badArgs(m);
            const g: proto.Granularity = if (eq(u8, member, "GetTextAtOffset")) proto.granularityOfBoundary(a[1]) else @fromBackingInt(a[1]);
            const u = proto.unitAt(s, a[0], g);
            try w.string(validUtf8(proto.slice(s, @intCast(u.start), @intCast(u.end))));
            try w.int32(@intCast(u.start));
            try w.int32(@intCast(u.end));
        } else if (eq(u8, member, "GetNSelections")) {
            try w.int32(@intFromBool(t.selection_start != t.selection_end));
        } else if (eq(u8, member, "GetSelection")) {
            const k = r.int32() catch return self.badArgs(m);
            const has = k == 0 and t.selection_start != t.selection_end;
            try w.int32(if (has) @intCast(proto.charOffset(s, t.selection_start)) else 0);
            try w.int32(if (has) @intCast(proto.charOffset(s, t.selection_end)) else 0);
        } else if (eq(u8, member, "GetCharacterExtents")) {
            const a = r.readArgs(struct { i32, u32 }) catch return self.badArgs(m);
            const e = self.rangeExtents(win, i, a[0], a[0] + 1, @fromBackingInt(a[1]));
            for (e) |v| try w.int32(v);
        } else if (eq(u8, member, "GetRangeExtents")) {
            const a = r.readArgs(struct { i32, i32, u32 }) catch return self.badArgs(m);
            const e = self.rangeExtents(win, i, a[0], a[1], @fromBackingInt(a[2]));
            for (e) |v| try w.int32(v);
        } else if (eq(u8, member, "GetOffsetAtPoint")) {
            const a = r.readArgs(struct { i32, i32, u32 }) catch return self.badArgs(m);
            const local = self.toWindow(.{ .node = .{ .win = win, .i = i } }, a[0], a[1], @fromBackingInt(a[2]));
            const count = proto.charCount(s);
            const b = n.bounds;
            const inside = @as(f32, @floatFromInt(local[0])) >= b.x and @as(f32, @floatFromInt(local[0])) < b.x + b.width;
            const frac = if (b.width > 0) (@as(f32, @floatFromInt(local[0])) - b.x) / b.width else 0;
            try w.int32(if (!inside or count == 0) -1 else @intFromFloat(@min(@as(f32, @floatFromInt(count - 1)), @floor(frac * @as(f32, @floatFromInt(count))))));
        } else if (eq(u8, member, "GetAttributes") or eq(u8, member, "GetAttributeRun")) {
            try w.beginArray("{ss}");
            try w.endArray();
            try w.int32(0);
            try w.int32(@intCast(proto.charCount(s)));
        } else if (eq(u8, member, "GetDefaultAttributes") or eq(u8, member, "GetDefaultAttributeSet")) {
            try w.beginArray("{ss}");
            try w.endArray();
        } else return false;
        try self.bus.reply(m);
        return true;
    }

    fn badArgs(self: *Bridge, m: *const dbus.Message) dbus.Error!bool {
        try self.bus.replyError(m, error_invalid_args, "unexpected arguments");
        return true;
    }

    /// Queue an action for the UI thread; it arrives as `.accessibility`.
    fn request(self: *Bridge, win: *Win, i: u32, action: types.AccessRequest.Action) void {
        self.platform.push(.{ .window = win.id, .data = .{ .accessibility = .{
            .node = win.cur.nodes.items[i].id,
            .snapshot = win.snapshot,
            .action = action,
        } } });
    }

    // ---- tree helpers ----------------------------------------------------

    fn nameOf(self: *Bridge, t: Target) []const u8 {
        return switch (t) {
            .root => validUtf8(self.platform.app_id),
            .window => |w| validUtf8(w.title.items),
            .node => |n| validUtf8(n.win.cur.nodes.items[n.i].name),
        };
    }

    fn childCount(self: *Bridge, t: Target) u32 {
        return switch (t) {
            .root => @intCast(self.windows.items.len),
            .window => |w| w.cur.top_count,
            .node => |n| n.win.cur.links.items[n.i].kids_len,
        };
    }

    fn childPath(self: *Bridge, t: Target, i: u32, buf: *PathBuf) ?[]const u8 {
        if (i >= self.childCount(t)) return null;
        return switch (t) {
            .root => self.windows.items[i].path(buf),
            .window => |w| w.nodePath(buf, w.cur.nodes.items[w.cur.kids.items[i]].id),
            .node => |n| n.win.nodePath(buf, n.win.cur.nodes.items[n.win.cur.kids.items[n.win.cur.links.items[n.i].kids_start + i]].id),
        };
    }

    fn indexInParent(self: *Bridge, t: Target) i32 {
        return switch (t) {
            .root => -1,
            .window => |w| for (self.windows.items, 0..) |x, i| {
                if (x == w) break @intCast(i);
            } else -1,
            .node => |n| @intCast(n.win.cur.links.items[n.i].index),
        };
    }

    fn writeParent(self: *Bridge, w: *dbus.Writer, t: Target) dbus.Error!void {
        var p: PathBuf = undefined;
        switch (t) {
            .root => try writeRef(w, self.desktop_name.slice(), self.desktop_path.slice()),
            .window => try writeRef(w, self.bus.uniqueName(), root_path),
            .node => |n| {
                const parent = n.win.cur.links.items[n.i].parent;
                const path = if (parent == none) n.win.path(&p) else n.win.nodePath(&p, n.win.cur.nodes.items[parent].id);
                try writeRef(w, self.bus.uniqueName(), path);
            },
        }
    }

    fn pathOf(_: *Bridge, t: Target, buf: *PathBuf) []const u8 {
        return switch (t) {
            .root => root_path,
            .window => |w| w.path(buf),
            .node => |n| n.win.nodePath(buf, n.win.cur.nodes.items[n.i].id),
        };
    }

    fn roleOf(t: Target) proto.Role {
        return switch (t) {
            .root => .application,
            .window => .frame,
            .node => |n| proto.roleOf(&n.win.cur.nodes.items[n.i]),
        };
    }

    fn statesOf(self: *Bridge, t: Target) proto.StateSet {
        return switch (t) {
            .root => .{},
            .window => |w| blk: {
                var s: proto.StateSet = .{};
                const live = self.platform.findWindow(w.id);
                const visible = if (live) |l| l.state.visible else true;
                for ([_]proto.State{ .enabled, .sensitive, .resizable, .focusable }) |st| s.set(st, true);
                s.set(.showing, visible);
                s.set(.visible, visible);
                s.set(.active, w.active);
                break :blk s;
            },
            .node => |n| proto.statesOf(&n.win.cur.nodes.items[n.i]),
        };
    }

    fn writeAttributes(_: *Bridge, w: *dbus.Writer, t: Target) dbus.Error!void {
        try w.beginArray("{ss}");
        try w.put(dbus.DictEntry([]const u8, []const u8){ .key = "toolkit", .value = "zer0" });
        if (t == .node) {
            const n = &t.node.win.cur.nodes.items[t.node.i];
            var buf: [16]u8 = undefined;
            if (n.level > 0) try w.put(dbus.DictEntry([]const u8, []const u8){ .key = "level", .value = std.fmt.bufPrint(&buf, "{d}", .{n.level}) catch unreachable });
            if (n.pos_in_set > 0) {
                try w.put(dbus.DictEntry([]const u8, []const u8){ .key = "posinset", .value = std.fmt.bufPrint(&buf, "{d}", .{n.pos_in_set}) catch unreachable });
                try w.put(dbus.DictEntry([]const u8, []const u8){ .key = "setsize", .value = std.fmt.bufPrint(&buf, "{d}", .{n.set_size}) catch unreachable });
            }
        }
        try w.endArray();
    }

    /// The window's position on screen, when the system reports it.
    fn windowOrigin(self: *Bridge, win: *Win) types.LogicalPoint {
        const live = self.platform.findWindow(win.id) orelse return .{};
        return live.state.position;
    }

    fn windowRect(self: *Bridge, win: *Win) types.LogicalRect {
        const live = self.platform.findWindow(win.id) orelse return .{};
        return .{ .width = live.state.logical.width, .height = live.state.logical.height };
    }

    /// Window-relative bounds of a target.
    fn localBounds(self: *Bridge, t: Target) types.LogicalRect {
        return switch (t) {
            .root => .{},
            .window => |w| self.windowRect(w),
            .node => |n| n.win.cur.nodes.items[n.i].bounds,
        };
    }

    fn targetWin(t: Target) ?*Win {
        return switch (t) {
            .root => null,
            .window => |w| w,
            .node => |n| n.win,
        };
    }

    fn extents(self: *Bridge, t: Target, coords: Coords) [4]i32 {
        var b = self.localBounds(t);
        const win = targetWin(t) orelse return .{ 0, 0, 0, 0 };
        switch (coords) {
            .window => {},
            .parent => if (t == .node) {
                const parent = win.cur.links.items[t.node.i].parent;
                if (parent != none) {
                    b.x -= win.cur.nodes.items[parent].bounds.x;
                    b.y -= win.cur.nodes.items[parent].bounds.y;
                }
            } else {
                const o = self.windowOrigin(win);
                b.x += o.x;
                b.y += o.y;
            },
            else => {
                const o = self.windowOrigin(win);
                b.x += o.x;
                b.y += o.y;
            },
        }
        return rectInts(b);
    }

    /// Convert a point in `coords` to window coordinates of `t`'s window.
    fn toWindow(self: *Bridge, t: Target, x: i32, y: i32, coords: Coords) [2]i32 {
        const win = targetWin(t) orelse return .{ x, y };
        switch (coords) {
            .window => return .{ x, y },
            .parent => if (t == .node) {
                const parent = win.cur.links.items[t.node.i].parent;
                if (parent == none) return .{ x, y };
                const pb = win.cur.nodes.items[parent].bounds;
                return .{ x + @as(i32, @intFromFloat(@round(pb.x))), y + @as(i32, @intFromFloat(@round(pb.y))) };
            } else return .{ x, y },
            else => {
                const o = self.windowOrigin(win);
                return .{ x - @as(i32, @intFromFloat(@round(o.x))), y - @as(i32, @intFromFloat(@round(o.y))) };
            },
        }
    }

    /// The frontmost descendant of `t` under a window-relative point.
    fn hitTest(self: *Bridge, t: Target, x: i32, y: i32, buf: *PathBuf) ?[]const u8 {
        _ = self;
        const win = targetWin(t) orelse return null;
        const tree = &win.cur;
        const fx: f32 = @floatFromInt(x);
        const fy: f32 = @floatFromInt(y);
        var start: u32 = 0;
        var len: u32 = tree.top_count;
        if (t == .node) {
            start = tree.links.items[t.node.i].kids_start;
            len = tree.links.items[t.node.i].kids_len;
        }
        var found: ?u32 = null;
        while (true) {
            var hit: ?u32 = null;
            var k = len;
            while (k > 0) {
                k -= 1;
                const c = tree.kids.items[start + k];
                if (tree.nodes.items[c].bounds.contains(fx, fy)) {
                    hit = c;
                    break;
                }
            }
            const c = hit orelse break;
            found = c;
            start = tree.links.items[c].kids_start;
            len = tree.links.items[c].kids_len;
        }
        return if (found) |i| win.nodePath(buf, tree.nodes.items[i].id) else null;
    }

    /// Approximate extents of a character range: zer0 does not export glyph
    /// positions, so characters share the node's width evenly.
    fn rangeExtents(self: *Bridge, win: *Win, i: u32, start: i32, end: i32, coords: Coords) [4]i32 {
        const n = &win.cur.nodes.items[i];
        const count: f32 = @floatFromInt(@max(1, proto.charCount(n.text.?.content)));
        const a: f32 = @floatFromInt(std.math.clamp(start, 0, @as(i32, @intFromFloat(count))));
        const b: f32 = @floatFromInt(std.math.clamp(@max(start, end), 0, @as(i32, @intFromFloat(count))));
        const full = self.extents(.{ .node = .{ .win = win, .i = i } }, coords);
        const wf: f32 = @floatFromInt(full[2]);
        const x0 = @as(f32, @floatFromInt(full[0])) + wf * a / count;
        return .{ @intFromFloat(@round(x0)), full[1], @intFromFloat(@round(wf * (b - a) / count)), full[3] };
    }
};

/// Above this many child additions and removals in one update, the rest
/// are not announced; clients re-read children when they next look.
const max_structural_events = 256;

fn rectInts(b: types.LogicalRect) [4]i32 {
    return .{ toInt(b.x), toInt(b.y), toInt(b.width), toInt(b.height) };
}

fn toInt(v: f32) i32 {
    if (!std.math.isFinite(v)) return 0;
    return @intFromFloat(std.math.clamp(@round(v), -1e9, 1e9));
}

fn writeRect(w: *dbus.Writer, r: [4]i32) dbus.Error!void {
    try w.beginStruct();
    for (r) |v| try w.int32(v);
    try w.endStruct();
}

/// An AT-SPI object reference, `(so)`.
pub fn writeRef(w: *dbus.Writer, bus_name: []const u8, path: []const u8) dbus.Error!void {
    try w.beginStruct();
    try w.string(bus_name);
    try w.objectPath(path);
    try w.endStruct();
}

/// D-Bus strings must be valid UTF-8; drop a name that is not rather than
/// fail the whole reply.
fn validUtf8(s: []const u8) []const u8 {
    return if (std.unicode.utf8ValidateSlice(s)) s else "";
}

fn locale() []const u8 {
    const raw = sys.env("LC_ALL") orelse sys.env("LC_MESSAGES") orelse sys.env("LANG") orelse "C";
    return if (raw.len == 0) "C" else validUtf8(raw);
}

const PathBuf = [96]u8;

/// A bus name or path copied out of a message.
const Buf = struct {
    bytes: [dbus.max_name_len]u8 = undefined,
    len: usize = 0,

    fn init(s: []const u8) Buf {
        var b: Buf = .{};
        b.len = @min(s.len, b.bytes.len);
        @memcpy(b.bytes[0..b.len], s[0..b.len]);
        return b;
    }

    fn slice(b: *const Buf) []const u8 {
        return b.bytes[0..b.len];
    }
};

const Win = struct {
    id: types.WindowId,
    title: std.ArrayList(u8) = .empty,
    snapshot: u64 = 0,
    /// Last reported Window:Activate state.
    active: bool = false,
    cur: Tree,
    spare: Tree,

    fn destroy(self: *Win, gpa: std.mem.Allocator) void {
        self.title.deinit(gpa);
        self.cur.deinit();
        self.spare.deinit();
        gpa.destroy(self);
    }

    fn path(self: *const Win, buf: *PathBuf) []const u8 {
        return std.fmt.bufPrint(buf, path_prefix ++ "w{d}", .{@backingInt(self.id)}) catch unreachable;
    }

    fn nodePath(self: *const Win, buf: *PathBuf, id: u64) []const u8 {
        return std.fmt.bufPrint(buf, path_prefix ++ "n{d}_{x}", .{ @backingInt(self.id), id }) catch unreachable;
    }
};

/// One published tree with its child lists, in the order it was given.
const Tree = struct {
    gpa: std.mem.Allocator,
    arena: std.heap.ArenaAllocator,
    nodes: std.ArrayList(types.AccessNode) = .empty,
    links: std.ArrayList(Link) = .empty,
    /// Child indices: the window's top-level nodes first, then each node's
    /// children at `Link.kids_start`.
    kids: std.ArrayList(u32) = .empty,
    top_count: u32 = 0,
    index: std.AutoHashMapUnmanaged(u64, u32) = .empty,

    const Link = struct {
        /// Index of the parent node, `none` for top-level nodes.
        parent: u32,
        kids_start: u32 = 0,
        kids_len: u32 = 0,
        /// Position among the parent's children.
        index: u32 = 0,
    };

    fn init(gpa: std.mem.Allocator) Tree {
        return .{ .gpa = gpa, .arena = .init(gpa) };
    }

    fn deinit(self: *Tree) void {
        self.arena.deinit();
        self.nodes.deinit(self.gpa);
        self.links.deinit(self.gpa);
        self.kids.deinit(self.gpa);
        self.index.deinit(self.gpa);
    }

    fn find(self: *const Tree, id: u64) ?u32 {
        return self.index.get(id);
    }

    fn parentId(self: *const Tree, i: u32) u64 {
        const p = self.links.items[i].parent;
        return if (p == none) 0 else self.nodes.items[p].id;
    }

    fn focused(self: *const Tree) ?u32 {
        for (self.nodes.items, 0..) |n, i| if (n.states.focused) return @intCast(i);
        return null;
    }

    /// Copy `src` (strings included) and link parents to children. A node
    /// whose parent is not earlier in the list becomes top-level.
    fn build(self: *Tree, src: []const types.AccessNode) !void {
        _ = self.arena.reset(.retain_capacity);
        const a = self.arena.allocator();
        self.nodes.clearRetainingCapacity();
        self.links.clearRetainingCapacity();
        self.kids.clearRetainingCapacity();
        self.index.clearRetainingCapacity();
        self.top_count = 0;
        try self.nodes.ensureTotalCapacity(self.gpa, src.len);
        try self.links.ensureTotalCapacity(self.gpa, src.len);
        try self.kids.ensureTotalCapacity(self.gpa, src.len);
        try self.index.ensureTotalCapacity(self.gpa, @intCast(src.len));
        for (src, 0..) |n, i| {
            var c = n;
            c.name = try a.dupe(u8, n.name);
            c.description = try a.dupe(u8, n.description);
            if (n.text) |t| c.text.?.content = try a.dupe(u8, t.content);
            self.nodes.appendAssumeCapacity(c);
            const gop = self.index.getOrPutAssumeCapacity(n.id);
            if (!gop.found_existing) gop.value_ptr.* = @intCast(i);
            const parent: u32 = if (n.parent != 0) (self.index.get(n.parent) orelse none) else none;
            self.links.appendAssumeCapacity(.{ .parent = if (parent != none and parent < i) parent else none });
        }
        // Count children, lay the lists out contiguously, then fill them in order.
        const links = self.links.items;
        for (links) |l| {
            if (l.parent == none) self.top_count += 1 else links[l.parent].kids_len += 1;
        }
        var next: u32 = self.top_count;
        for (links) |*l| {
            l.kids_start = next;
            next += l.kids_len;
            l.kids_len = 0;
        }
        self.kids.items.len = src.len;
        var top: u32 = 0;
        for (links, 0..) |*l, i| {
            if (l.parent == none) {
                l.index = top;
                self.kids.items[top] = @intCast(i);
                top += 1;
            } else {
                const p = &links[l.parent];
                l.index = p.kids_len;
                self.kids.items[p.kids_start + p.kids_len] = @intCast(i);
                p.kids_len += 1;
            }
        }
    }
};

// ---- tests -----------------------------------------------------------------

const testing = std.testing;

test {
    _ = proto;
}

test "trees link pre-ordered nodes into child lists" {
    var t: Tree = .init(testing.allocator);
    defer t.deinit();
    try t.build(&.{
        .{ .id = 1, .role = .group, .name = "panel" },
        .{ .id = 2, .parent = 1, .role = .button, .name = "a" },
        .{ .id = 3, .parent = 1, .role = .button, .name = "b" },
        .{ .id = 4, .role = .label, .name = "top" },
        .{ .id = 5, .parent = 3, .role = .label },
        .{ .id = 6, .parent = 99, .role = .label },
    });
    try testing.expectEqual(@as(u32, 3), t.top_count);
    try testing.expectEqualSlices(u32, &.{ 0, 3, 5 }, t.kids.items[0..3]);
    const l1 = t.links.items[0];
    try testing.expectEqual(@as(u32, 2), l1.kids_len);
    try testing.expectEqual(@as(u32, 2), t.kids.items[l1.kids_start + 1]);
    try testing.expectEqual(@as(u32, 1), t.links.items[2].index);
    try testing.expectEqual(@as(u32, 2), t.links.items[4].parent);
    try testing.expectEqual(none, t.links.items[5].parent);
    try testing.expectEqual(@as(u32, 2), t.links.items[5].index);
    try testing.expectEqualStrings("panel", t.nodes.items[t.find(1).?].name);
}

/// A bridge talking to a test client over a socket pair, on a headless
/// platform with one window.
const Harness = struct {
    plat: *os.Platform,
    win: *os.Window,
    bridge: *Bridge,
    client: dbus.Connection,

    fn init() !Harness {
        const plat = try os.Platform.init(.{ .allocator = testing.allocator, .backend = .headless, .app_id = "dev.zer0.test" });
        errdefer plat.deinit();
        const win = try plat.createWindow(.{ .title = "Main", .size = .{ .width = 400, .height = 300 } });
        var ends = try dbus.Connection.pair(testing.allocator, .{});
        errdefer ends[0].deinit();
        const bridge = try Bridge.fromConnection(plat, ends[1]);
        return .{ .plat = plat, .win = win, .bridge = bridge, .client = ends[0] };
    }

    fn deinit(h: *Harness) void {
        h.client.deinit();
        h.bridge.deinit();
        h.plat.deinit();
    }

    /// Call a method on the bridge and return its reply.
    fn call(h: *Harness, path: []const u8, iface: []const u8, member: []const u8, args: anytype) !dbus.Message {
        try h.client.writer().args(args);
        const serial = try h.client.send(dbus.methodCall(null, path, iface, member));
        try testing.expect(try h.bridge.bus.wait(std.time.ns_per_s));
        h.bridge.service();
        return h.client.waitReply(serial, std.time.ns_per_s);
    }

    /// Signals the bridge has sent, as "Member:detail:d1" lines.
    fn signals(h: *Harness, out: *std.ArrayList(u8)) !void {
        out.clearRetainingCapacity();
        _ = try h.client.wait(10 * std.time.ns_per_ms);
        while (try h.client.dispatch()) |m| {
            if (m.kind != .signal) continue;
            var r = m.reader();
            const detail = try r.string();
            const d1 = try r.int32();
            try out.print(testing.allocator, "{s}:{s}:{d} ", .{ m.member.?, detail, d1 });
        }
    }
};

const sample = [_]types.AccessNode{
    .{ .id = 10, .role = .group, .name = "Card", .bounds = .{ .x = 10, .y = 10, .width = 200, .height = 100 } },
    .{ .id = 11, .parent = 10, .role = .button, .name = "Increment", .states = .{ .focusable = true, .actionable = true }, .bounds = .{ .x = 20, .y = 20, .width = 60, .height = 30 } },
    .{ .id = 12, .parent = 10, .role = .label, .name = "0", .text = .{ .content = "0" }, .bounds = .{ .x = 100, .y = 20, .width = 40, .height = 30 } },
    .{ .id = 13, .role = .slider, .name = "Volume", .value = .{ .current = 0.5, .step = 0.1 }, .states = .{ .focusable = true } },
};

test "bridge answers tree, role, state and component queries" {
    var h = try Harness.init();
    defer h.deinit();
    try h.bridge.update(h.win, "Main", 1, &sample);
    var p: PathBuf = undefined;
    const wpath = h.bridge.windows.items[0].path(&p);

    var m = try h.call(root_path, "org.a11y.atspi.Accessible", "GetChildren", .{});
    try testing.expectEqualStrings("a(so)", m.signature);
    var r = m.reader();
    var arr = try r.array();
    var ref = try arr.structure();
    try testing.expectEqualStrings("", try ref.string());
    try testing.expectEqualStrings(wpath, try ref.objectPath());
    try testing.expect(!arr.more());

    m = try h.call(wpath, "org.a11y.atspi.Accessible", "GetRole", .{});
    r = m.reader();
    try testing.expectEqual(@as(u32, 23), try r.uint32());

    m = try h.call(wpath, props_iface, "Get", .{ "org.a11y.atspi.Accessible", "ChildCount" });
    r = m.reader();
    var v = try r.variant();
    try testing.expectEqual(@as(i32, 2), try v.int32());

    const button = "/org/a11y/atspi/accessible/n1_b";
    m = try h.call(button, "org.a11y.atspi.Accessible", "GetState", .{});
    try testing.expectEqualStrings("au", m.signature);
    r = m.reader();
    arr = try r.array();
    const lo = try arr.uint32();
    try testing.expect(lo & (1 << 11) != 0 and lo & (1 << 8) != 0);

    m = try h.call(button, props_iface, "Get", .{ "org.a11y.atspi.Accessible", "Parent" });
    r = m.reader();
    v = try r.variant();
    ref = try v.structure();
    _ = try ref.string();
    try testing.expectEqualStrings("/org/a11y/atspi/accessible/n1_a", try ref.objectPath());

    m = try h.call(button, "org.a11y.atspi.Component", "GetExtents", .{@as(u32, 1)});
    try testing.expectEqualStrings("(iiii)", m.signature);
    r = m.reader();
    try testing.expectEqual([4]i32{ 20, 20, 60, 30 }, (try r.readArgs(struct { struct { i32, i32, i32, i32 } }))[0]);
    m = try h.call(button, "org.a11y.atspi.Component", "GetExtents", .{@as(u32, 2)});
    r = m.reader();
    try testing.expectEqual(@as(i32, 10), (try r.readArgs(struct { struct { i32, i32, i32, i32 } }))[0][0]);

    m = try h.call(wpath, "org.a11y.atspi.Component", "GetAccessibleAtPoint", .{ @as(i32, 25), @as(i32, 25), @as(u32, 1) });
    r = m.reader();
    ref = try r.structure();
    _ = try ref.string();
    try testing.expectEqualStrings(button, try ref.objectPath());

    m = try h.call(button, "org.a11y.atspi.Accessible", "GetInterfaces", .{});
    r = m.reader();
    arr = try r.array();
    try testing.expectEqualStrings("org.a11y.atspi.Accessible", try arr.string());
    try testing.expectEqualStrings("org.a11y.atspi.Component", try arr.string());
    try testing.expectEqualStrings("org.a11y.atspi.Action", try arr.string());
    try testing.expect(!arr.more());
    m = try h.call("/org/a11y/atspi/accessible/n1_c", props_iface, "GetAll", .{"org.a11y.atspi.Text"});
    try testing.expectEqualStrings("a{sv}", m.signature);

    m = try h.call("/org/a11y/atspi/accessible/n1_77", "org.a11y.atspi.Accessible", "GetRole", .{});
    try testing.expectEqual(dbus.Kind.error_reply, m.kind);
    m = try h.call(button, "org.a11y.atspi.Value", "GetMinimumValue", .{});
    try testing.expectEqual(dbus.Kind.error_reply, m.kind);
    m = try h.call(button, "org.freedesktop.DBus.Introspectable", "Introspect", .{});
    r = m.reader();
    try testing.expect(std.mem.indexOf(u8, try r.string(), "org.a11y.atspi.Action") != null);
}

test "actions, focus and values arrive as platform events" {
    var h = try Harness.init();
    defer h.deinit();
    try h.bridge.update(h.win, "Main", 7, &sample);
    while (h.plat.next()) |_| {}
    var m = try h.call("/org/a11y/atspi/accessible/n1_b", "org.a11y.atspi.Action", "DoAction", .{@as(i32, 0)});
    var r = m.reader();
    try testing.expect(try r.boolean());
    m = try h.call("/org/a11y/atspi/accessible/n1_b", "org.a11y.atspi.Action", "GetName", .{@as(i32, 0)});
    r = m.reader();
    try testing.expectEqualStrings("click", try r.string());
    m = try h.call("/org/a11y/atspi/accessible/n1_d", "org.a11y.atspi.Component", "GrabFocus", .{});
    try h.client.writer().args(.{ "org.a11y.atspi.Value", "CurrentValue", dbus.Variant(f64){ .value = 4.0 } });
    const serial = try h.client.send(dbus.methodCall(null, "/org/a11y/atspi/accessible/n1_d", props_iface, "Set"));
    _ = try h.bridge.bus.wait(std.time.ns_per_s);
    h.bridge.service();
    m = try h.client.waitReply(serial, std.time.ns_per_s);
    try testing.expectEqual(dbus.Kind.method_return, m.kind);

    const want = [_]types.AccessRequest{
        .{ .node = 11, .snapshot = 7, .action = .activate },
        .{ .node = 13, .snapshot = 7, .action = .focus },
        .{ .node = 13, .snapshot = 7, .action = .{ .set_value = 1.0 } },
    };
    for (want) |w| {
        const e = h.plat.next().?;
        try testing.expectEqual(h.win.id, e.window);
        try testing.expectEqualDeep(w, e.data.accessibility);
    }
}

test "text interface answers in characters" {
    var h = try Harness.init();
    defer h.deinit();
    const nodes = [_]types.AccessNode{.{ .id = 5, .role = .text_input, .name = "Search", .states = .{ .editable = true }, .text = .{ .content = "héllo wörld", .caret = 7, .selection_start = 7, .selection_end = 13 }, .bounds = .{ .width = 110, .height = 20 } }};
    try h.bridge.update(h.win, "Main", 1, &nodes);
    const path = "/org/a11y/atspi/accessible/n1_5";
    var m = try h.call(path, props_iface, "Get", .{ "org.a11y.atspi.Text", "CaretOffset" });
    var r = m.reader();
    var v = try r.variant();
    try testing.expectEqual(@as(i32, 6), try v.int32());
    m = try h.call(path, "org.a11y.atspi.Text", "GetText", .{ @as(i32, 1), @as(i32, 4) });
    r = m.reader();
    try testing.expectEqualStrings("éll", try r.string());
    m = try h.call(path, "org.a11y.atspi.Text", "GetStringAtOffset", .{ @as(i32, 8), @as(u32, 1) });
    r = m.reader();
    const word = try r.readArgs(struct { []const u8, i32, i32 });
    try testing.expectEqualStrings("wörld", word[0]);
    try testing.expectEqual(@as(i32, 6), word[1]);
    m = try h.call(path, "org.a11y.atspi.Text", "GetSelection", .{@as(i32, 0)});
    r = m.reader();
    try testing.expectEqual(struct { i32, i32 }{ 6, 11 }, try r.readArgs(struct { i32, i32 }));
    m = try h.call(path, "org.a11y.atspi.Text", "GetCharacterAtOffset", .{@as(i32, 1)});
    r = m.reader();
    try testing.expectEqual(@as(i32, 'é'), try r.int32());
    m = try h.call(path, "org.a11y.atspi.Text", "GetCharacterExtents", .{ @as(i32, 1), @as(u32, 1) });
    r = m.reader();
    try testing.expectEqual(struct { i32, i32, i32, i32 }{ 10, 0, 10, 20 }, try r.readArgs(struct { i32, i32, i32, i32 }));
}

test "updates emit coalesced events for what changed" {
    var h = try Harness.init();
    defer h.deinit();
    h.plat.push(.{ .window = h.win.id, .data = .{ .focus = true } });
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(testing.allocator);
    try h.bridge.update(h.win, "Main", 1, &sample);
    try h.signals(&out);
    try testing.expectEqualStrings("ChildrenChanged:add:0 Create::0 StateChanged:active:1 Activate::0 ", out.items);

    var next = sample;
    next[1].states.focused = true;
    next[2].name = "1";
    next[2].text = .{ .content = "1", .caret = 1 };
    next[3].value.?.current = 0.6;
    try h.bridge.update(h.win, "Main", 2, next[0..3]);
    try h.signals(&out);
    try testing.expectEqualStrings("ChildrenChanged:remove:1 PropertyChange:accessible-name:0 TextChanged:delete:0 TextChanged:insert:0 StateChanged:focused:1 Focus::0 ", out.items);

    next[1].states.checked = true;
    try h.bridge.update(h.win, "Main", 3, next[0..3]);
    try h.signals(&out);
    try testing.expectEqualStrings("StateChanged:checked:1 ", out.items);

    h.plat.push(.{ .window = h.win.id, .data = .{ .focus = false } });
    h.bridge.windowFocus(h.win.id, false);
    try h.signals(&out);
    try testing.expectEqualStrings("StateChanged:active:0 Deactivate::0 ", out.items);

    h.bridge.removeWindow(h.win.id);
    try h.signals(&out);
    try testing.expectEqualStrings("Destroy::0 ChildrenChanged:remove:0 ", out.items);
}

test "structure changes replay in order: removals, then additions at final indices" {
    var h = try Harness.init();
    defer h.deinit();
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(testing.allocator);
    const a = [_]types.AccessNode{
        .{ .id = 1, .role = .listbox },
        .{ .id = 2, .parent = 1, .role = .option },
        .{ .id = 3, .parent = 1, .role = .option },
        .{ .id = 4, .parent = 1, .role = .option },
        .{ .id = 5, .role = .group },
    };
    try h.bridge.update(h.win, "Main", 1, &a);
    try h.signals(&out);
    // Insert before the first row and drop the last: only those two are announced.
    const b = [_]types.AccessNode{ .{ .id = 1, .role = .listbox }, .{ .id = 9, .parent = 1, .role = .option }, a[1], a[2], a[4] };
    try h.bridge.update(h.win, "Main", 2, &b);
    try h.signals(&out);
    try testing.expectEqualStrings("ChildrenChanged:remove:2 ChildrenChanged:add:0 ", out.items);
    // Swap two rows: the list's survivors are removed and added back in order; a
    // row moved to another parent is removed there and added here.
    const c = [_]types.AccessNode{ .{ .id = 1, .role = .listbox }, a[2], .{ .id = 9, .parent = 1, .role = .option }, .{ .id = 5, .role = .group }, .{ .id = 2, .parent = 5, .role = .option } };
    try h.bridge.update(h.win, "Main", 3, &c);
    try h.signals(&out);
    try testing.expectEqualStrings("ChildrenChanged:remove:0 ChildrenChanged:remove:1 ChildrenChanged:remove:2 ChildrenChanged:add:0 ChildrenChanged:add:1 ChildrenChanged:add:0 ", out.items);

    const m = try h.call(cache_path, "org.a11y.atspi.Cache", "GetItems", .{});
    try testing.expectEqualStrings("a((so)(so)(so)iiassusau)", m.signature);
    var r = m.reader();
    var arr = try r.array();
    var count: usize = 0;
    while (arr.more()) : (count += 1) try arr.skip();
    try testing.expectEqual(@as(usize, 2 + c.len), count);
}
