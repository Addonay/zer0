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
//! exact; screen ones add the window's origin, which the X server is asked
//! for each time. Wayland never tells a client where its window is, so
//! there screen coordinates equal window coordinates, the same limitation
//! GTK 4 has.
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
    scratch_matches: std.ArrayList(u32) = .empty,

    /// Connect to the accessibility bus and embed under the registry. Errors
    /// mean there is no accessibility bus; the platform then runs without.
    pub fn connect(platform: *os.Platform) !*Bridge {
        // The switch GTK and Qt honour for turning their bridges off.
        if (sys.env("NO_AT_BRIDGE")) |v| if (std.mem.eql(u8, v, "1")) return error.Disabled;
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
        self.scratch_matches.deinit(self.allocator);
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

    /// How long to wait for a reader's next question after answering one, and
    /// for how long in all before the window gets to go on.
    const next_question_ns = std.time.ns_per_ms;
    const service_budget_ns = 4 * std.time.ns_per_ms;

    /// Flush output and answer every query that has arrived. A reader asks
    /// one thing at a time and waits for the answer, so stay a moment for the
    /// next: a window that keeps drawing would otherwise answer one a frame,
    /// and a large table would take minutes to read.
    pub fn service(self: *Bridge) void {
        const until = sys.nowNs() + service_budget_ns;
        var asked = false;
        while (true) {
            const m = (self.bus.dispatch() catch {
                self.broken = true;
                return;
            }) orelse {
                if (!asked or sys.nowNs() >= until) return;
                asked = false;
                var fds = [1]sys.pollfd{.{ .fd = self.bus.fd(), .events = sys.POLL.IN, .revents = 0 }};
                if (sys.pollFds(&fds, next_question_ns) == 0) return;
                continue;
            };
            if (m.kind == .method_call) asked = true;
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
        if (is_new) try win.title.appendSlice(self.allocator, title) else try self.setTitle(window.id, title);
        try win.spare.build(nodes);
        if (!is_new) try self.findReordered(&win.cur, &win.spare);
        std.mem.swap(Tree, &win.cur, &win.spare);
        if (is_new) {
            var p: PathBuf = undefined;
            self.emit(root_path, event_object, "ChildrenChanged", "add", @intCast(self.windows.items.len - 1), 0, .{ .ref = win.path(&p) });
            self.emit(win.path(&p), "org.a11y.atspi.Event.Window", "Create", "", 0, 0, .{ .str = title });
            if (window.state.focused) self.windowFocus(window.id, true);
        } else self.emitChanges(win, &win.spare, &win.cur);
    }

    /// Rename a published window.
    pub fn setTitle(self: *Bridge, id: types.WindowId, title: []const u8) !void {
        const win = self.findWin(id) orelse return;
        if (std.mem.eql(u8, win.title.items, title)) return;
        win.title.clearRetainingCapacity();
        try win.title.appendSlice(self.allocator, title);
        var p: PathBuf = undefined;
        self.emit(win.path(&p), event_object, "PropertyChange", "accessible-name", 0, 0, .{ .str = title });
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
        const reordered = &self.scratch_reordered;
        for (old.nodes.items, 0..) |*n, i| {
            const parent = old.links.items[i].parent;
            const parent_id = if (parent == none) 0 else old.nodes.items[parent].id;
            const new_parent: ?u32 = if (parent == none) null else new.find(parent_id);
            if (parent != none and new_parent == null) continue; // the parent's removal covers it
            const moved = if (new.find(n.id)) |ni| new.parentId(ni) != parent_id or reordered.isSet(if (new_parent) |np| np + 1 else 0) else true;
            if (!moved) continue;
            const parent_path = if (parent == none) win.path(&q) else win.nodePath(&q, parent_id);
            self.emit(parent_path, event_object, "ChildrenChanged", "remove", @intCast(old.links.items[i].index), 0, .{ .ref = win.nodePath(&p, n.id) });
        }
        var focus: ?u32 = null;
        // Containers whose selection changed, told once per update.
        var sel_changed: [8]u32 = undefined;
        var sel_count: usize = 0;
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
            if (n.states.selected != o.states.selected) if (nearestOf(new, i, proto.isSelectionContainer)) |c| {
                const seen = for (sel_changed[0..sel_count]) |x| {
                    if (x == c) break true;
                } else false;
                if (!seen and sel_count < sel_changed.len) {
                    sel_changed[sel_count] = c;
                    sel_count += 1;
                }
            };
            if (n.states.focused and !o.states.focused) focus = i;
            if (!n.states.focused and o.states.focused) self.emit(path, event_object, "StateChanged", "focused", 0, 0, .{ .int = 0 });
            if (n.active_descendant != o.active_descendant and n.active_descendant != 0 and new.find(n.active_descendant) != null) {
                self.emit(path, event_object, "ActiveDescendantChanged", "", 0, 0, .{ .ref = win.nodePath(&q, n.active_descendant) });
            }
            if (n.text) |t| self.emitTextChanges(path, if (o.text) |ot| ot else .{ .content = "" }, t, n.role == .text_input);
        }
        for (sel_changed[0..sel_count]) |c| self.emit(win.nodePath(&p, new.nodes.items[c].id), event_object, "SelectionChanged", "", 0, 0, .{ .int = 0 });
        if (focus) |i| self.emitFocus(win, i);
    }

    /// Have screen readers speak `text` now, without moving focus. `polite`
    /// waits for current speech to end; `assertive` interrupts it.
    pub fn announce(self: *Bridge, id: types.WindowId, text: []const u8, politeness: types.Politeness) void {
        const win = self.findWin(id) orelse return;
        var p: PathBuf = undefined;
        self.emit(win.path(&p), event_object, "Announcement", "", @backingInt(politeness), 0, .{ .str = text });
    }

    /// Mark in `scratch_reordered` the parents (by new index + 1; 0 is the
    /// window) whose surviving children are no longer in their old order.
    fn findReordered(self: *Bridge, old: *const Tree, new: *const Tree) !void {
        const n = new.nodes.items.len + 1;
        try self.scratch_last.resize(self.allocator, n);
        @memset(self.scratch_last.items, none);
        try self.scratch_reordered.resize(self.allocator, n, false);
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
                .window => {
                    s.insert(.component);
                    s.insert(.collection);
                },
                .node => |n| {
                    const node = &n.win.cur.nodes.items[n.i];
                    s.insert(.component);
                    if (node.states.actionable) s.insert(.action);
                    if (node.value != null) s.insert(.value);
                    if (node.text != null) s.insert(.text);
                    if (node.text != null and node.role == .text_input) s.insert(.editable_text);
                    if (proto.isSelectionContainer(node.role)) s.insert(.selection);
                    if (node.role == .table) s.insert(.table);
                    if (node.role == .table_cell or node.role == .column_header) s.insert(.table_cell);
                    if (isContainer(node.role)) s.insert(.collection);
                },
            }
            return s;
        }
    };

    /// Nodes that hold others and are searched with Collection, as Orca does
    /// for quick navigation.
    fn isContainer(role: types.AccessRole) bool {
        return switch (role) {
            .unknown, .group, .region, .dialog, .scroll_area, .table, .list, .listbox, .tree, .menu, .menu_bar, .toolbar, .tab_list => true,
            else => false,
        };
    }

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
            .selection => &.{"NSelectedChildren"},
            .table => &.{ "NRows", "NColumns", "Caption", "Summary", "NSelectedRows", "NSelectedColumns" },
            .table_cell => &.{ "ColumnSpan", "Position", "RowSpan", "Table" },
            .component, .editable_text, .collection => &.{},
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
            .selection => if (target == .node) {
                if (eq(name, "NSelectedChildren")) return putVariant(w, "i", @as(i32, @intCast(selCount(target.node.win, target.node.i, true))));
            },
            .table => if (target == .node) {
                const tw = target.node.win;
                const ti = target.node.i;
                if (eq(name, "NRows")) return putVariant(w, "i", @as(i32, @intCast(tableRows(tw, ti))));
                if (eq(name, "NColumns")) return putVariant(w, "i", @as(i32, @intCast(tableColumns(tw, ti))));
                if (eq(name, "NSelectedRows")) return putVariant(w, "i", @as(i32, @intCast(selCount(tw, ti, true))));
                if (eq(name, "NSelectedColumns")) return putVariant(w, "i", @as(i32, 0));
                if (eq(name, "Caption") or eq(name, "Summary")) {
                    try w.beginVariant("(so)");
                    try writeRef(w, "", null_path);
                    try w.endVariant();
                    return true;
                }
            },
            .table_cell => if (target == .node) {
                const cw = target.node.win;
                const pos = cellPosition(cw, target.node.i);
                if (eq(name, "ColumnSpan") or eq(name, "RowSpan")) return putVariant(w, "i", @as(i32, 1));
                if (eq(name, "Position")) {
                    try w.beginVariant("(ii)");
                    try w.beginStruct();
                    try w.int32(pos.row);
                    try w.int32(pos.column);
                    try w.endStruct();
                    try w.endVariant();
                    return true;
                }
                if (eq(name, "Table")) {
                    var p: PathBuf = undefined;
                    try w.beginVariant("(so)");
                    if (pos.table) |ti| try writeRef(w, self.bus.uniqueName(), cw.nodePath(&p, cw.cur.nodes.items[ti].id)) else try writeRef(w, "", null_path);
                    try w.endVariant();
                    return true;
                }
            },
            .component, .editable_text, .collection => {},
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
            .editable_text => self.callEditableText(m, target.node.win, target.node.i, member),
            .selection => self.callSelection(m, target.node.win, target.node.i, member),
            .table => self.callTable(m, target.node.win, target.node.i, member),
            .table_cell => self.callTableCell(m, target.node.win, target.node.i, member),
            .collection => self.callCollection(m, target, member),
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
            if (target == .node) try self.writeRelations(w, target.node.win, target.node.i);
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
                const hit = hitTest(target, local[0], local[1], &p);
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
            if (target == .node) self.request(target.node.win, target.node.i, .scroll_to);
            try w.boolean(target == .node);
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
            const o = r.int32() catch return self.badArgs(m);
            self.request(win, i, .{ .set_caret = byteAt(s, o) });
            try w.boolean(true);
        } else if (eq(u8, member, "SetSelection") or eq(u8, member, "AddSelection")) {
            const set = eq(u8, member, "SetSelection");
            const k: i32 = if (set) r.int32() catch return self.badArgs(m) else 0;
            const a = r.readArgs(struct { i32, i32 }) catch return self.badArgs(m);
            // A field holds one selection.
            const ok = k == 0 and (set or t.selection_start == t.selection_end);
            if (ok) self.request(win, i, .{ .set_selection = .{ .start = byteAt(s, a[0]), .end = byteAt(s, a[1]) } });
            try w.boolean(ok);
        } else if (eq(u8, member, "RemoveSelection")) {
            const k = r.int32() catch return self.badArgs(m);
            const ok = k == 0 and t.selection_start != t.selection_end;
            if (ok) self.request(win, i, .{ .set_caret = t.caret });
            try w.boolean(ok);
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

    fn callEditableText(self: *Bridge, m: *const dbus.Message, win: *Win, i: u32, member: []const u8) dbus.Error!bool {
        const eq = std.mem.eql;
        const n = &win.cur.nodes.items[i];
        const s = n.text.?.content;
        const w = self.bus.writer();
        var r = m.reader();
        const can_edit = n.states.editable and !n.states.disabled;
        if (eq(u8, member, "SetTextContents")) {
            const text = r.string() catch return self.badArgs(m);
            const copy = self.platform.events.dupe(text);
            const ok = can_edit and copy != null;
            if (ok) self.request(win, i, .{ .set_text = copy.? });
            try w.boolean(ok);
        } else if (eq(u8, member, "InsertText")) {
            const a = r.readArgs(struct { i32, []const u8, i32 }) catch return self.badArgs(m);
            // `length` counts characters of `text` to insert.
            const text = if (a[2] >= 0) proto.slice(a[1], 0, a[2]) else a[1];
            const copy = self.platform.events.dupe(text);
            const ok = can_edit and copy != null;
            if (ok) self.request(win, i, .{ .insert_text = .{ .offset = byteAt(s, a[0]), .text = copy.? } });
            try w.boolean(ok);
        } else if (eq(u8, member, "CopyText")) {
            const a = r.readArgs(struct { i32, i32 }) catch return self.badArgs(m);
            if (!n.states.protected) self.request(win, i, .{ .copy_text = rangeOf(s, a[0], a[1]) });
            self.bus.writer().reset();
        } else if (eq(u8, member, "CutText") or eq(u8, member, "DeleteText")) {
            const a = r.readArgs(struct { i32, i32 }) catch return self.badArgs(m);
            const range = rangeOf(s, a[0], a[1]);
            const ok = can_edit and range.end > range.start and !(n.states.protected and eq(u8, member, "CutText"));
            if (ok) self.request(win, i, if (eq(u8, member, "CutText")) .{ .cut_text = range } else .{ .delete_text = range });
            try w.boolean(ok);
        } else if (eq(u8, member, "PasteText")) {
            const o = r.int32() catch return self.badArgs(m);
            if (can_edit) self.request(win, i, .{ .paste_text = byteAt(s, o) });
            try w.boolean(can_edit);
        } else return false;
        try self.bus.reply(m);
        return true;
    }

    fn callSelection(self: *Bridge, m: *const dbus.Message, win: *Win, ci: u32, member: []const u8) dbus.Error!bool {
        const eq = std.mem.eql;
        const w = self.bus.writer();
        var r = m.reader();
        if (eq(u8, member, "GetSelectedChild")) {
            const k = r.int32() catch return self.badArgs(m);
            const item = if (k >= 0) selItem(win, ci, @intCast(k), true) else null;
            var p: PathBuf = undefined;
            if (item) |it| try writeRef(w, self.bus.uniqueName(), win.nodePath(&p, win.cur.nodes.items[it].id)) else try writeRef(w, "", null_path);
        } else if (eq(u8, member, "SelectChild") or eq(u8, member, "IsChildSelected")) {
            const k = r.int32() catch return self.badArgs(m);
            const item = if (k >= 0) selItem(win, ci, @intCast(k), false) else null;
            if (eq(u8, member, "SelectChild")) {
                const ok = item != null and !win.cur.nodes.items[item.?].states.disabled;
                if (ok) self.request(win, item.?, .{ .select = true });
                try w.boolean(ok);
            } else try w.boolean(if (item) |it| win.cur.nodes.items[it].states.selected else false);
        } else if (eq(u8, member, "DeselectSelectedChild") or eq(u8, member, "DeselectChild")) {
            _ = r.int32() catch return self.badArgs(m);
            // zer0's lists hold one chosen row that the app owns; a reader
            // can choose another but not leave none.
            try w.boolean(false);
        } else if (eq(u8, member, "SelectAll") or eq(u8, member, "ClearSelection")) {
            try w.boolean(false);
        } else return false;
        try self.bus.reply(m);
        return true;
    }

    fn callTable(self: *Bridge, m: *const dbus.Message, win: *Win, ti: u32, member: []const u8) dbus.Error!bool {
        const eq = std.mem.eql;
        const w = self.bus.writer();
        var r = m.reader();
        var p: PathBuf = undefined;
        const cols: i32 = @intCast(@max(1, tableColumns(win, ti)));
        if (eq(u8, member, "GetAccessibleAt")) {
            const a = r.readArgs(struct { i32, i32 }) catch return self.badArgs(m);
            const cell = if (rowWithIndex(win, ti, a[0])) |row| cellOf(&win.cur, row, a[1]) else null;
            if (cell) |c| try writeRef(w, self.bus.uniqueName(), win.nodePath(&p, win.cur.nodes.items[c].id)) else try writeRef(w, "", null_path);
        } else if (eq(u8, member, "GetIndexAt")) {
            const a = r.readArgs(struct { i32, i32 }) catch return self.badArgs(m);
            try w.int32(a[0] * cols + a[1]);
        } else if (eq(u8, member, "GetRowAtIndex") or eq(u8, member, "GetColumnAtIndex")) {
            const k = r.int32() catch return self.badArgs(m);
            try w.int32(if (k < 0) -1 else if (eq(u8, member, "GetRowAtIndex")) @divTrunc(k, cols) else @mod(k, cols));
        } else if (eq(u8, member, "GetRowDescription")) {
            _ = r.int32() catch return self.badArgs(m);
            try w.string("");
        } else if (eq(u8, member, "GetColumnDescription")) {
            const c = r.int32() catch return self.badArgs(m);
            const head = columnHeader(win, ti, c);
            try w.string(if (head) |h| validUtf8(win.cur.nodes.items[h].name) else "");
        } else if (eq(u8, member, "GetRowExtentAt") or eq(u8, member, "GetColumnExtentAt")) {
            _ = r.readArgs(struct { i32, i32 }) catch return self.badArgs(m);
            try w.int32(1);
        } else if (eq(u8, member, "GetRowHeader") or eq(u8, member, "GetColumnHeader")) {
            const k = r.int32() catch return self.badArgs(m);
            const head = if (eq(u8, member, "GetColumnHeader")) columnHeader(win, ti, k) else null;
            if (head) |h| try writeRef(w, self.bus.uniqueName(), win.nodePath(&p, win.cur.nodes.items[h].id)) else try writeRef(w, "", null_path);
        } else if (eq(u8, member, "GetSelectedRows")) {
            try w.beginArray("i");
            var it = RowIter.init(win, ti);
            while (it.next()) |row| if (win.cur.nodes.items[row.node].states.selected) try w.int32(row.index);
            try w.endArray();
        } else if (eq(u8, member, "GetSelectedColumns")) {
            try w.beginArray("i");
            try w.endArray();
        } else if (eq(u8, member, "IsRowSelected") or eq(u8, member, "AddRowSelection")) {
            const k = r.int32() catch return self.badArgs(m);
            const row = rowWithIndex(win, ti, k);
            if (eq(u8, member, "IsRowSelected")) try w.boolean(if (row) |x| win.cur.nodes.items[x].states.selected else false) else {
                if (row) |x| self.request(win, x, .{ .select = true });
                try w.boolean(row != null);
            }
        } else if (eq(u8, member, "IsSelected")) {
            const a = r.readArgs(struct { i32, i32 }) catch return self.badArgs(m);
            const row = rowWithIndex(win, ti, a[0]);
            try w.boolean(if (row) |x| win.cur.nodes.items[x].states.selected else false);
        } else if (eq(u8, member, "IsColumnSelected") or eq(u8, member, "AddColumnSelection") or eq(u8, member, "RemoveColumnSelection") or eq(u8, member, "RemoveRowSelection")) {
            _ = r.int32() catch return self.badArgs(m);
            try w.boolean(false);
        } else if (eq(u8, member, "GetRowColumnExtentsAtIndex")) {
            const k = r.int32() catch return self.badArgs(m);
            const row_i = @divTrunc(@max(k, 0), cols);
            const row = if (k >= 0) rowWithIndex(win, ti, row_i) else null;
            try w.boolean(row != null);
            try w.int32(if (row != null) row_i else -1);
            try w.int32(if (row != null) @mod(k, cols) else -1);
            try w.int32(1);
            try w.int32(1);
            try w.boolean(if (row) |x| win.cur.nodes.items[x].states.selected else false);
        } else return false;
        try self.bus.reply(m);
        return true;
    }

    fn callTableCell(self: *Bridge, m: *const dbus.Message, win: *Win, ci: u32, member: []const u8) dbus.Error!bool {
        const eq = std.mem.eql;
        const w = self.bus.writer();
        const pos = cellPosition(win, ci);
        if (eq(u8, member, "GetRowColumnSpan")) {
            try w.int32(pos.row);
            try w.int32(pos.column);
            try w.int32(1);
            try w.int32(1);
        } else if (eq(u8, member, "GetRowHeaderCells") or eq(u8, member, "GetColumnHeaderCells")) {
            try w.beginArray("(so)");
            if (eq(u8, member, "GetColumnHeaderCells")) if (pos.table) |ti| if (columnHeader(win, ti, pos.column)) |h| if (h != ci) {
                var p: PathBuf = undefined;
                try writeRef(w, self.bus.uniqueName(), win.nodePath(&p, win.cur.nodes.items[h].id));
            };
            try w.endArray();
        } else return false;
        try self.bus.reply(m);
        return true;
    }

    fn callCollection(self: *Bridge, m: *const dbus.Message, target: Target, member: []const u8) dbus.Error!bool {
        const eq = std.mem.eql;
        const win = targetWin(target) orelse return false;
        const tree = &win.cur;
        const w = self.bus.writer();
        var r = m.reader();
        var p: PathBuf = undefined;
        // The collection is the target's subtree, in canonical (pre-)order.
        const lo: u32 = if (target == .node) target.node.i + 1 else 0;
        const hi: u32 = if (target == .node) subtreeEnd(tree, target.node.i) else @intCast(tree.nodes.items.len);
        if (eq(u8, member, "GetActiveDescendant")) {
            const ad: u64 = if (target == .node) tree.nodes.items[target.node.i].active_descendant else 0;
            if (ad != 0 and tree.find(ad) != null) try writeRef(w, self.bus.uniqueName(), win.nodePath(&p, ad)) else try writeRef(w, "", null_path);
            try self.bus.reply(m);
            return true;
        }
        const is_matches = eq(u8, member, "GetMatches");
        const is_to = eq(u8, member, "GetMatchesTo");
        if (!is_matches and !is_to and !eq(u8, member, "GetMatchesFrom")) return false;
        var current: ?u32 = null;
        if (!is_matches) {
            const cur_path = r.objectPath() catch return self.badArgs(m);
            const t = self.resolve(cur_path) orelse return self.badArgs(m);
            if (t != .node or t.node.win != win) return self.badArgs(m);
            current = t.node.i;
        }
        var rule = MatchRule.read(&r) catch return self.badArgs(m);
        const order: proto.SortOrder = @fromBackingInt(r.uint32() catch return self.badArgs(m));
        var traversal: proto.TreeTraversal = .inorder;
        if (!is_matches) traversal = @fromBackingInt(r.uint32() catch return self.badArgs(m));
        if (is_to) _ = r.boolean() catch return self.badArgs(m); // limit_scope: the collection already bounds it
        const count = r.int32() catch return self.badArgs(m);
        const traverse = r.boolean() catch return self.badArgs(m);

        const matches = &self.scratch_matches;
        matches.clearRetainingCapacity();
        var j = lo;
        while (j < hi) : (j += 1) {
            if (current) |c| {
                const in_range = switch (traversal) {
                    .restrict_children => j > c and isUnder(tree, j, c),
                    .restrict_sibling => tree.links.items[j].parent == tree.links.items[c].parent and (if (is_to) j < c else j > c),
                    else => if (is_to) j < c else j > c,
                };
                if (!in_range) continue;
            }
            // Without traversal only the collection's direct children count.
            if (!traverse and target == .node and tree.links.items[j].parent != target.node.i) continue;
            if (!traverse and target == .window and tree.links.items[j].parent != none) continue;
            if (!rule.matches(self, win, j)) continue;
            try matches.append(self.allocator, j);
        }
        if (proto.isReverse(order)) std.mem.reverse(u32, matches.items);
        const limit: usize = if (count > 0) @min(@as(usize, @intCast(count)), matches.items.len) else matches.items.len;
        try w.beginArray("(so)");
        for (matches.items[0..limit]) |k| try writeRef(w, self.bus.uniqueName(), win.nodePath(&p, tree.nodes.items[k].id));
        try w.endArray();
        try self.bus.reply(m);
        return true;
    }

    /// A Collection match rule, `(aiia{ss}iaiiasib)`. Strings point into
    /// the message being answered.
    const MatchRule = struct {
        states: u64 = 0,
        state_match: proto.MatchType = .invalid,
        attrs: [8][2][]const u8 = undefined,
        attr_len: usize = 0,
        attr_match: proto.MatchType = .invalid,
        roles: [5]u32 = @splat(0),
        role_match: proto.MatchType = .invalid,
        ifaces: [8][]const u8 = undefined,
        iface_len: usize = 0,
        iface_match: proto.MatchType = .invalid,
        invert: bool = false,

        fn read(r: *dbus.Reader) dbus.DecodeError!MatchRule {
            var rule: MatchRule = .{};
            var s = try r.structure();
            var states = try s.array();
            var k: u6 = 0;
            while (states.more()) : (k +%= 1) {
                const word: u32 = @bitCast(try states.int32());
                if (k < 2) rule.states |= @as(u64, word) << (@as(u6, k) * 32);
            }
            rule.state_match = @fromBackingInt(@intCast(try s.int32()));
            var attrs = try s.array();
            while (attrs.more()) {
                var e = try attrs.dictEntry();
                const key = try e.string();
                const val = try e.string();
                if (rule.attr_len < rule.attrs.len) {
                    rule.attrs[rule.attr_len] = .{ key, val };
                    rule.attr_len += 1;
                }
            }
            rule.attr_match = @fromBackingInt(@intCast(try s.int32()));
            var roles = try s.array();
            var ri: usize = 0;
            while (roles.more()) : (ri += 1) {
                const word: u32 = @bitCast(try roles.int32());
                if (ri < rule.roles.len) rule.roles[ri] = word;
            }
            rule.role_match = @fromBackingInt(@intCast(try s.int32()));
            var ifaces = try s.array();
            while (ifaces.more()) {
                const name = try ifaces.string();
                if (rule.iface_len < rule.ifaces.len) {
                    rule.ifaces[rule.iface_len] = name;
                    rule.iface_len += 1;
                }
            }
            rule.iface_match = @fromBackingInt(@intCast(try s.int32()));
            rule.invert = try s.boolean();
            return rule;
        }

        fn matches(rule: *const MatchRule, bridge: *Bridge, win: *Win, i: u32) bool {
            const t: Target = .{ .node = .{ .win = win, .i = i } };
            const n = &win.cur.nodes.items[i];
            const states = bridge.statesOf(t).bits;
            const role: u32 = @backingInt(proto.roleOf(n));
            const ok = setMatch(rule.state_match, rule.states != 0, rule.states & states == rule.states, rule.states & states != 0, states == 0) and
                rule.attrMatch(bridge, t) and
                setMatch(rule.role_match, anyBit(&rule.roles), roleIn(&rule.roles, role), roleIn(&rule.roles, role), false) and
                rule.ifaceMatch(t);
            return ok != rule.invert;
        }

        /// How AT-SPI combines a rule's set with an object's: an empty rule
        /// set matches everything except under `empty`.
        fn setMatch(kind: proto.MatchType, has_rule: bool, all: bool, any: bool, object_empty: bool) bool {
            return switch (kind) {
                .all => !has_rule or all,
                .any => !has_rule or any,
                .none => !has_rule or !any,
                .empty => object_empty or !has_rule,
                else => true,
            };
        }

        fn anyBit(words: []const u32) bool {
            for (words) |x| if (x != 0) return true;
            return false;
        }

        fn roleIn(words: []const u32, role: u32) bool {
            const k = role / 32;
            return k < words.len and (words[k] >> @intCast(role % 32)) & 1 != 0;
        }

        fn attrMatch(rule: *const MatchRule, bridge: *Bridge, t: Target) bool {
            if (rule.attr_len == 0) return true;
            var found: usize = 0;
            for (rule.attrs[0..rule.attr_len]) |kv| {
                if (bridge.attributeIs(t, kv[0], kv[1])) found += 1;
            }
            return switch (rule.attr_match) {
                .all => found == rule.attr_len,
                .any => found > 0,
                .none => found == 0,
                else => true,
            };
        }

        fn ifaceMatch(rule: *const MatchRule, t: Target) bool {
            if (rule.iface_len == 0) return true;
            const have = t.interfaces();
            var found: usize = 0;
            for (rule.ifaces[0..rule.iface_len]) |name| {
                var it = have.iterator();
                while (it.next()) |iface| {
                    const full = iface.dbusName();
                    const short = full["org.a11y.atspi.".len..];
                    if (std.ascii.eqlIgnoreCase(name, full) or std.ascii.eqlIgnoreCase(name, short)) {
                        found += 1;
                        break;
                    }
                }
            }
            return switch (rule.iface_match) {
                .all => found == rule.iface_len,
                .any => found > 0,
                .none => found == 0,
                else => true,
            };
        }
    };

    /// Whether `t`'s attributes (as `GetAttributes` sends them) hold
    /// `key` with `value`.
    fn attributeIs(_: *Bridge, t: Target, key: []const u8, value: []const u8) bool {
        const eq = std.mem.eql;
        if (eq(u8, key, "toolkit")) return eq(u8, value, "zer0");
        if (t != .node) return false;
        const n = &t.node.win.cur.nodes.items[t.node.i];
        var buf: [16]u8 = undefined;
        const v: []const u8 = if (eq(u8, key, "level") and n.level > 0)
            std.fmt.bufPrint(&buf, "{d}", .{n.level}) catch unreachable
        else if (eq(u8, key, "posinset") and n.pos_in_set > 0)
            std.fmt.bufPrint(&buf, "{d}", .{n.pos_in_set}) catch unreachable
        else if (eq(u8, key, "setsize") and n.set_size > 0)
            std.fmt.bufPrint(&buf, "{d}", .{n.set_size}) catch unreachable
        else if ((eq(u8, key, "live") or eq(u8, key, "container-live")) and n.live != .off)
            (if (n.live == .assertive) "assertive" else "polite")
        else
            return false;
        return eq(u8, v, value);
    }

    /// Relations of node `i`: the caption naming it and the text describing
    /// it, and the reverse ones for nodes that caption or describe others.
    fn writeRelations(self: *Bridge, w: *dbus.Writer, win: *Win, i: u32) dbus.Error!void {
        const tree = &win.cur;
        const n = &tree.nodes.items[i];
        var p: PathBuf = undefined;
        const forward = [_]struct { proto.Relation, u64 }{ .{ .labelled_by, n.labelled_by }, .{ .described_by, n.described_by } };
        for (forward) |f| if (f[1] != 0 and tree.find(f[1]) != null) {
            try w.beginStruct();
            try w.uint32(@backingInt(f[0]));
            try w.beginArray("(so)");
            try writeRef(w, self.bus.uniqueName(), win.nodePath(&p, f[1]));
            try w.endArray();
            try w.endStruct();
        };
        for ([_]proto.Relation{ .label_for, .description_for }) |rel| {
            var any = false;
            for (tree.nodes.items) |*o| {
                const points = if (rel == .label_for) o.labelled_by else o.described_by;
                if (points != n.id) continue;
                if (!any) {
                    try w.beginStruct();
                    try w.uint32(@backingInt(rel));
                    try w.beginArray("(so)");
                    any = true;
                }
                try writeRef(w, self.bus.uniqueName(), win.nodePath(&p, o.id));
            }
            if (any) {
                try w.endArray();
                try w.endStruct();
            }
        }
    }

    // ---- selection and table structure ---------------------------------

    fn selItem(win: *Win, ci: u32, nth: u32, only_selected: bool) ?u32 {
        const tree = &win.cur;
        var k: u32 = 0;
        var j = ci + 1;
        const end = subtreeEnd(tree, ci);
        while (j < end) : (j += 1) {
            if (!isSelItemOf(tree, j, ci, only_selected)) continue;
            if (k == nth) return j;
            k += 1;
        }
        return null;
    }

    fn selCount(win: *Win, ci: u32, only_selected: bool) u32 {
        const tree = &win.cur;
        var k: u32 = 0;
        var j = ci + 1;
        const end = subtreeEnd(tree, ci);
        while (j < end) : (j += 1) {
            if (isSelItemOf(tree, j, ci, only_selected)) k += 1;
        }
        return k;
    }

    fn isSelItemOf(tree: *const Tree, j: u32, ci: u32, only_selected: bool) bool {
        const n = &tree.nodes.items[j];
        if (!proto.isSelectable(n.role)) return false;
        if (only_selected and !n.states.selected) return false;
        return nearestOf(tree, j, proto.isSelectionContainer) == ci;
    }

    /// Rows of a table in order, with their AT-SPI row index. A table that
    /// builds only the rows in sight declares how many there are
    /// (`set_size`), and its rows their position, so indices stay true.
    const RowIter = struct {
        tree: *const Tree,
        table: u32,
        j: u32,
        end: u32,
        ordinal: i32 = 0,
        header_rows: i32,

        const Row = struct { node: u32, index: i32 };

        fn init(win: *Win, ti: u32) RowIter {
            const tree = &win.cur;
            var it: RowIter = .{ .tree = tree, .table = ti, .j = ti + 1, .end = subtreeEnd(tree, ti), .header_rows = 0 };
            var probe = it;
            while (probe.nextRaw()) |row| {
                if (isHeaderRow(tree, row)) it.header_rows += 1;
            }
            return it;
        }

        fn nextRaw(it: *RowIter) ?u32 {
            while (it.j < it.end) {
                const j = it.j;
                it.j += 1;
                if (it.tree.nodes.items[j].role != .table_row) continue;
                if (nearestOf(it.tree, j, isTable) != it.table) continue;
                return j;
            }
            return null;
        }

        fn next(it: *RowIter) ?Row {
            const j = it.nextRaw() orelse return null;
            const n = &it.tree.nodes.items[j];
            const declared = it.tree.nodes.items[it.table].set_size > 0;
            const index = if (declared and n.pos_in_set > 0 and !isHeaderRow(it.tree, j)) it.header_rows + @as(i32, @intCast(n.pos_in_set)) - 1 else it.ordinal;
            it.ordinal += 1;
            return .{ .node = j, .index = index };
        }
    };

    fn isTable(role: types.AccessRole) bool {
        return role == .table;
    }

    fn isHeaderRow(tree: *const Tree, row: u32) bool {
        const c = cellOf(tree, row, 0) orelse return false;
        return tree.nodes.items[c].role == .column_header;
    }

    fn tableRows(win: *Win, ti: u32) u32 {
        var it = RowIter.init(win, ti);
        var built: u32 = 0;
        var top: i32 = -1;
        while (it.next()) |row| {
            built += 1;
            top = @max(top, row.index);
        }
        const declared = win.cur.nodes.items[ti].set_size;
        const total: u32 = if (declared > 0) @as(u32, @intCast(it.header_rows)) + declared else built;
        return @max(total, @as(u32, @intCast(top + 1)));
    }

    fn tableColumns(win: *Win, ti: u32) u32 {
        var it = RowIter.init(win, ti);
        var most: u32 = 0;
        while (it.next()) |row| most = @max(most, cellCount(&win.cur, row.node));
        return most;
    }

    fn rowWithIndex(win: *Win, ti: u32, index: i32) ?u32 {
        var it = RowIter.init(win, ti);
        while (it.next()) |row| if (row.index == index) return row.node;
        return null;
    }

    fn isCell(role: types.AccessRole) bool {
        return role == .table_cell or role == .column_header;
    }

    fn cellCount(tree: *const Tree, row: u32) u32 {
        const l = tree.links.items[row];
        var k: u32 = 0;
        for (tree.kids.items[l.kids_start..][0..l.kids_len]) |c| {
            if (isCell(tree.nodes.items[c].role)) k += 1;
        }
        return k;
    }

    fn cellOf(tree: *const Tree, row: u32, column: i32) ?u32 {
        if (column < 0) return null;
        const l = tree.links.items[row];
        var k: i32 = 0;
        for (tree.kids.items[l.kids_start..][0..l.kids_len]) |c| {
            if (!isCell(tree.nodes.items[c].role)) continue;
            if (k == column) return c;
            k += 1;
        }
        return null;
    }

    fn columnHeader(win: *Win, ti: u32, column: i32) ?u32 {
        var it = RowIter.init(win, ti);
        while (it.next()) |row| if (isHeaderRow(&win.cur, row.node)) return cellOf(&win.cur, row.node, column);
        return null;
    }

    const CellPos = struct { row: i32 = -1, column: i32 = -1, table: ?u32 = null };

    fn cellPosition(win: *Win, ci: u32) CellPos {
        const tree = &win.cur;
        const row = tree.links.items[ci].parent;
        if (row == none or tree.nodes.items[row].role != .table_row) return .{};
        var out: CellPos = .{ .table = nearestOf(tree, row, isTable) };
        const l = tree.links.items[row];
        var k: i32 = 0;
        for (tree.kids.items[l.kids_start..][0..l.kids_len]) |c| {
            if (c == ci) out.column = k;
            if (isCell(tree.nodes.items[c].role)) k += 1;
        }
        if (out.table) |ti| {
            var it = RowIter.init(win, ti);
            while (it.next()) |r| if (r.node == row) {
                out.row = r.index;
            };
        }
        return out;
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
                if (n.set_size > 0) try w.put(dbus.DictEntry([]const u8, []const u8){ .key = "setsize", .value = std.fmt.bufPrint(&buf, "{d}", .{n.set_size}) catch unreachable });
            }
            // Live regions as ARIA names them; the speaking is done by Announcement events.
            if (n.live != .off) {
                const v: []const u8 = if (n.live == .assertive) "assertive" else "polite";
                try w.put(dbus.DictEntry([]const u8, []const u8){ .key = "live", .value = v });
                try w.put(dbus.DictEntry([]const u8, []const u8){ .key = "container-live", .value = v });
            }
        }
        try w.endArray();
    }

    /// The window's position on screen, when the system reports it.
    fn windowOrigin(self: *Bridge, win: *Win) types.LogicalPoint {
        const live = self.platform.findWindow(win.id) orelse return .{};
        return live.screenOrigin() orelse .{};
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
    fn hitTest(t: Target, x: i32, y: i32, buf: *PathBuf) ?[]const u8 {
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

/// Index just past `i`'s subtree; the tree is pre-order, so the subtree
/// is the run of nodes after it that descend from it.
fn subtreeEnd(tree: *const Tree, i: u32) u32 {
    var j = i + 1;
    while (j < tree.nodes.items.len and isUnder(tree, j, i)) j += 1;
    return j;
}

fn isUnder(tree: *const Tree, j: u32, i: u32) bool {
    var p = tree.links.items[j].parent;
    while (p != none) : (p = tree.links.items[p].parent) {
        if (p == i) return true;
    }
    return false;
}

/// The nearest proper ancestor of `j` whose role passes `pred`.
fn nearestOf(tree: *const Tree, j: u32, comptime pred: fn (types.AccessRole) bool) ?u32 {
    var p = tree.links.items[j].parent;
    while (p != none) : (p = tree.links.items[p].parent) {
        if (pred(tree.nodes.items[p].role)) return p;
    }
    return null;
}

/// A character offset from a client as a byte offset into `s`.
fn byteAt(s: []const u8, char_off: i32) u32 {
    return @intCast(proto.byteOffset(s, @intCast(std.math.clamp(char_off, 0, @as(i32, @intCast(proto.charCount(s)))))));
}

fn rangeOf(s: []const u8, a: i32, b: i32) types.AccessRequest.Range {
    const x = byteAt(s, @min(a, b));
    const y = byteAt(s, if (b < 0) @intCast(proto.charCount(s)) else @max(a, b));
    return .{ .start = x, .end = y };
}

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
        return h.send(path, iface, member);
    }

    /// Send what is already in the client's writer as a call.
    fn send(h: *Harness, path: []const u8, iface: []const u8, member: []const u8) !dbus.Message {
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

const rich = [_]types.AccessNode{
    .{ .id = 1, .role = .group, .name = "Form" },
    .{ .id = 2, .parent = 1, .role = .label, .name = "Name", .text = .{ .content = "Name" } },
    .{ .id = 3, .parent = 1, .role = .text_input, .name = "Name", .labelled_by = 2, .described_by = 4, .states = .{ .editable = true, .focusable = true, .multi_line = true }, .text = .{ .content = "aé c", .caret = 1 } },
    .{ .id = 4, .parent = 1, .role = .label, .name = "Help", .live = .polite },
    .{ .id = 5, .role = .listbox, .name = "Size" },
    .{ .id = 6, .parent = 5, .role = .option, .name = "A", .pos_in_set = 1, .set_size = 2 },
    .{ .id = 7, .parent = 5, .role = .option, .name = "B", .pos_in_set = 2, .set_size = 2, .states = .{ .selected = true } },
    .{ .id = 8, .role = .table, .name = "Files", .set_size = 10 },
    .{ .id = 9, .parent = 8, .role = .table_row },
    .{ .id = 10, .parent = 9, .role = .column_header, .name = "Name" },
    .{ .id = 11, .parent = 9, .role = .column_header, .name = "Size" },
    .{ .id = 12, .parent = 8, .role = .table_row, .pos_in_set = 5, .set_size = 10, .states = .{ .selected = true } },
    .{ .id = 13, .parent = 12, .role = .table_cell, .name = "x" },
    .{ .id = 14, .parent = 12, .role = .table_cell, .name = "y" },
};

fn readRefPath(r: *dbus.Reader) ![]const u8 {
    var ref = try r.structure();
    _ = try ref.string();
    return ref.objectPath();
}

test "relations, editable text, selection and text caret requests" {
    var h = try Harness.init();
    defer h.deinit();
    try h.bridge.update(h.win, "Main", 3, &rich);
    while (h.plat.next()) |_| {}

    var m = try h.call("/org/a11y/atspi/accessible/n1_3", "org.a11y.atspi.Accessible", "GetRelationSet", .{});
    try testing.expectEqualStrings("a(ua(so))", m.signature);
    var r = m.reader();
    var arr = try r.array();
    var rel = try arr.structure();
    try testing.expectEqual(@as(u32, 2), try rel.uint32());
    var targets = try rel.array();
    try testing.expectEqualStrings("/org/a11y/atspi/accessible/n1_2", try readRefPath(&targets));
    rel = try arr.structure();
    try testing.expectEqual(@as(u32, 18), try rel.uint32());
    try testing.expect(!arr.more());
    m = try h.call("/org/a11y/atspi/accessible/n1_2", "org.a11y.atspi.Accessible", "GetRelationSet", .{});
    r = m.reader();
    arr = try r.array();
    rel = try arr.structure();
    try testing.expectEqual(@as(u32, 1), try rel.uint32());
    targets = try rel.array();
    try testing.expectEqualStrings("/org/a11y/atspi/accessible/n1_3", try readRefPath(&targets));

    // A text area is multi-line; its interfaces include EditableText.
    m = try h.call("/org/a11y/atspi/accessible/n1_3", "org.a11y.atspi.Accessible", "GetState", .{});
    r = m.reader();
    arr = try r.array();
    try testing.expect((try arr.uint32()) & (1 << 17) != 0);
    m = try h.call("/org/a11y/atspi/accessible/n1_3", "org.a11y.atspi.Accessible", "GetInterfaces", .{});
    r = m.reader();
    arr = try r.array();
    var names: std.ArrayList(u8) = .empty;
    defer names.deinit(testing.allocator);
    while (arr.more()) try names.print(testing.allocator, "{s} ", .{(try arr.string())["org.a11y.atspi.".len..]});
    try testing.expectEqualStrings("Accessible Component Text EditableText ", names.items);

    // Character offsets become byte offsets ("é" is two bytes).
    _ = try h.call("/org/a11y/atspi/accessible/n1_3", "org.a11y.atspi.EditableText", "InsertText", .{ @as(i32, 2), "Zz", @as(i32, 1) });
    _ = try h.call("/org/a11y/atspi/accessible/n1_3", "org.a11y.atspi.EditableText", "DeleteText", .{ @as(i32, 0), @as(i32, 2) });
    _ = try h.call("/org/a11y/atspi/accessible/n1_3", "org.a11y.atspi.Text", "SetCaretOffset", .{@as(i32, 4)});
    _ = try h.call("/org/a11y/atspi/accessible/n1_3", "org.a11y.atspi.Text", "AddSelection", .{ @as(i32, 1), @as(i32, 3) });
    _ = try h.call("/org/a11y/atspi/accessible/n1_3", "org.a11y.atspi.EditableText", "SetTextContents", .{"new"});
    _ = try h.call("/org/a11y/atspi/accessible/n1_3", "org.a11y.atspi.EditableText", "PasteText", .{@as(i32, 1)});
    m = try h.call("/org/a11y/atspi/accessible/n1_2", "org.a11y.atspi.EditableText", "SetTextContents", .{"no"});
    try testing.expectEqual(dbus.Kind.error_reply, m.kind);

    const Want = types.AccessRequest.Action;
    var e = h.plat.next().?;
    try testing.expectEqualDeep(Want{ .insert_text = .{ .offset = 3, .text = "Z" } }, e.data.accessibility.action);
    e = h.plat.next().?;
    try testing.expectEqualDeep(Want{ .delete_text = .{ .start = 0, .end = 3 } }, e.data.accessibility.action);
    e = h.plat.next().?;
    try testing.expectEqualDeep(Want{ .set_caret = 5 }, e.data.accessibility.action);
    e = h.plat.next().?;
    try testing.expectEqualDeep(Want{ .set_selection = .{ .start = 1, .end = 4 } }, e.data.accessibility.action);
    e = h.plat.next().?;
    try testing.expectEqualDeep(Want{ .set_text = "new" }, e.data.accessibility.action);
    e = h.plat.next().?;
    try testing.expectEqualDeep(Want{ .paste_text = 1 }, e.data.accessibility.action);

    // Selection over the list's options.
    m = try h.call("/org/a11y/atspi/accessible/n1_5", props_iface, "Get", .{ "org.a11y.atspi.Selection", "NSelectedChildren" });
    r = m.reader();
    var v = try r.variant();
    try testing.expectEqual(@as(i32, 1), try v.int32());
    m = try h.call("/org/a11y/atspi/accessible/n1_5", "org.a11y.atspi.Selection", "GetSelectedChild", .{@as(i32, 0)});
    r = m.reader();
    try testing.expectEqualStrings("/org/a11y/atspi/accessible/n1_7", try readRefPath(&r));
    m = try h.call("/org/a11y/atspi/accessible/n1_5", "org.a11y.atspi.Selection", "IsChildSelected", .{@as(i32, 0)});
    r = m.reader();
    try testing.expect(!try r.boolean());
    m = try h.call("/org/a11y/atspi/accessible/n1_5", "org.a11y.atspi.Selection", "SelectChild", .{@as(i32, 0)});
    r = m.reader();
    try testing.expect(try r.boolean());
    e = h.plat.next().?;
    try testing.expectEqual(@as(u64, 6), e.data.accessibility.node);
    try testing.expectEqualDeep(Want{ .select = true }, e.data.accessibility.action);
    m = try h.call("/org/a11y/atspi/accessible/n1_6", "org.a11y.atspi.Component", "ScrollTo", .{@as(u32, 0)});
    e = h.plat.next().?;
    try testing.expectEqualDeep(Want.scroll_to, e.data.accessibility.action);

    // Attributes carry the position and the live setting.
    m = try h.call("/org/a11y/atspi/accessible/n1_4", "org.a11y.atspi.Accessible", "GetAttributes", .{});
    r = m.reader();
    arr = try r.array();
    names.clearRetainingCapacity();
    while (arr.more()) {
        var kv = try arr.dictEntry();
        try names.print(testing.allocator, "{s}={s} ", .{ try kv.string(), try kv.string() });
    }
    try testing.expectEqualStrings("toolkit=zer0 live=polite container-live=polite ", names.items);
}

test "tables answer by row and column, counting rows not built" {
    var h = try Harness.init();
    defer h.deinit();
    try h.bridge.update(h.win, "Main", 1, &rich);
    const table = "/org/a11y/atspi/accessible/n1_8";
    var m = try h.call(table, props_iface, "Get", .{ "org.a11y.atspi.Table", "NRows" });
    var r = m.reader();
    var v = try r.variant();
    try testing.expectEqual(@as(i32, 11), try v.int32());
    m = try h.call(table, props_iface, "Get", .{ "org.a11y.atspi.Table", "NColumns" });
    r = m.reader();
    v = try r.variant();
    try testing.expectEqual(@as(i32, 2), try v.int32());
    m = try h.call(table, "org.a11y.atspi.Table", "GetAccessibleAt", .{ @as(i32, 5), @as(i32, 1) });
    r = m.reader();
    try testing.expectEqualStrings("/org/a11y/atspi/accessible/n1_e", try readRefPath(&r));
    m = try h.call(table, "org.a11y.atspi.Table", "GetAccessibleAt", .{ @as(i32, 3), @as(i32, 0) });
    r = m.reader();
    try testing.expectEqualStrings(null_path, try readRefPath(&r));
    m = try h.call(table, "org.a11y.atspi.Table", "GetColumnHeader", .{@as(i32, 1)});
    r = m.reader();
    try testing.expectEqualStrings("/org/a11y/atspi/accessible/n1_b", try readRefPath(&r));
    m = try h.call(table, "org.a11y.atspi.Table", "GetColumnDescription", .{@as(i32, 0)});
    r = m.reader();
    try testing.expectEqualStrings("Name", try r.string());
    m = try h.call(table, "org.a11y.atspi.Table", "GetSelectedRows", .{});
    r = m.reader();
    var arr = try r.array();
    try testing.expectEqual(@as(i32, 5), try arr.int32());
    try testing.expect(!arr.more());

    const cell = "/org/a11y/atspi/accessible/n1_e";
    m = try h.call(cell, props_iface, "Get", .{ "org.a11y.atspi.TableCell", "Position" });
    r = m.reader();
    v = try r.variant();
    var pos = try v.structure();
    try testing.expectEqual(@as(i32, 5), try pos.int32());
    try testing.expectEqual(@as(i32, 1), try pos.int32());
    m = try h.call(cell, "org.a11y.atspi.TableCell", "GetColumnHeaderCells", .{});
    r = m.reader();
    arr = try r.array();
    try testing.expectEqualStrings("/org/a11y/atspi/accessible/n1_b", try readRefPath(&arr));
    m = try h.call(cell, "org.a11y.atspi.TableCell", "GetRowColumnSpan", .{});
    r = m.reader();
    try testing.expectEqual(struct { i32, i32, i32, i32 }{ 5, 1, 1, 1 }, try r.readArgs(struct { i32, i32, i32, i32 }));
}

/// Write a Collection match rule: roles (AT-SPI numbers) under `role_match`.
fn writeRule(w: *dbus.Writer, roles: []const u32, role_match: i32, states: u64, invert: bool) !void {
    try w.beginStruct();
    try w.beginArray("i");
    try w.int32(@bitCast(@as(u32, @truncate(states))));
    try w.int32(@bitCast(@as(u32, @truncate(states >> 32))));
    try w.endArray();
    try w.int32(if (states != 0) 1 else 0);
    try w.beginArray("{ss}");
    try w.endArray();
    try w.int32(0);
    var words: [5]u32 = @splat(0);
    for (roles) |x| words[x / 32] |= @as(u32, 1) << @intCast(x % 32);
    try w.beginArray("i");
    for (words) |x| try w.int32(@bitCast(x));
    try w.endArray();
    try w.int32(role_match);
    try w.beginArray("s");
    try w.endArray();
    try w.int32(0);
    try w.boolean(invert);
    try w.endStruct();
}

test "collection finds matches for quick navigation" {
    var h = try Harness.init();
    defer h.deinit();
    try h.bridge.update(h.win, "Main", 1, &rich);
    var p: PathBuf = undefined;
    const wpath = h.bridge.windows.items[0].path(&p);
    // Every list item (options are list items) in the window, in order.
    var w = h.client.writer();
    try writeRule(w, &.{@backingInt(proto.Role.list_item)}, 2, 0, false);
    try w.args(.{ @as(u32, 1), @as(i32, 0), true });
    var m = try h.send(wpath, "org.a11y.atspi.Collection", "GetMatches");
    try testing.expectEqual(dbus.Kind.method_return, m.kind);
    var r = m.reader();
    var arr = try r.array();
    try testing.expectEqualStrings("/org/a11y/atspi/accessible/n1_6", try readRefPath(&arr));
    try testing.expectEqualStrings("/org/a11y/atspi/accessible/n1_7", try readRefPath(&arr));
    try testing.expect(!arr.more());
    // Selected nodes after the first option, newest first, at most one.
    w = h.client.writer();
    try w.objectPath("/org/a11y/atspi/accessible/n1_6");
    try writeRule(w, &.{}, 0, @as(u64, 1) << @backingInt(proto.State.selected), false);
    try w.args(.{ @as(u32, 4), @as(u32, 2), @as(i32, 1), true });
    m = try h.send(wpath, "org.a11y.atspi.Collection", "GetMatchesFrom");
    try testing.expectEqual(dbus.Kind.method_return, m.kind);
    r = m.reader();
    arr = try r.array();
    try testing.expectEqualStrings("/org/a11y/atspi/accessible/n1_c", try readRefPath(&arr));
    try testing.expect(!arr.more());
}

test "announcements and selection changes reach clients as events" {
    var h = try Harness.init();
    defer h.deinit();
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(testing.allocator);
    try h.bridge.update(h.win, "Main", 1, &rich);
    try h.signals(&out);
    h.bridge.announce(h.win.id, "Saved", .assertive);
    try h.signals(&out);
    try testing.expectEqualStrings("Announcement::2 ", out.items);
    var next = rich;
    next[5].states.selected = true;
    next[6].states.selected = false;
    try h.bridge.update(h.win, "Main", 2, &next);
    try h.signals(&out);
    try testing.expectEqualStrings("StateChanged:selected:1 StateChanged:selected:0 SelectionChanged::0 ", out.items);
}
