//! Desktop services over the session bus: file dialogs, opening files and
//! links, notifications and keeping the session awake.
//!
//! Everything goes through the connection `System` already holds
//! (system.zig), which hands over every message it does not use. Nothing
//! here blocks: calls are sent, and replies and signals are matched in
//! `handle` as `Platform.pump` reads them. Results reach the application as
//! events through a `Sink`.
//!
//! - Portal requests (FileChooser, OpenURI, Inhibit) follow the
//!   org.freedesktop.portal.Request protocol: a `handle_token` makes the
//!   request's object path known before the call, the `Response` signal on
//!   that path is subscribed to first, and a reply naming another path (old
//!   portals) moves the subscription there. `cancel` closes the request with
//!   `Request.Close` and reports `cancelled` itself, since the portal sends no
//!   `Response` after a close.
//! - Notifications go to org.freedesktop.Notifications. Its capabilities are
//!   asked once, without blocking, and notifications wait until they are
//!   known (the body is escaped for servers that read markup). Without that
//!   service the portal's Notification interface is used.
//! - Inhibiting uses the portal's `Inhibit`, released with `Request.Close`,
//!   and `org.freedesktop.ScreenSaver` for idle when the portal fails.
//! - When the bus drops, every open request fails at once.
//!
//! `Fake` stands in for all of it on the headless backend, so tests can run
//! a whole round trip without a desktop.
const std = @import("std");
const builtin = @import("builtin");
const types = @import("../types.zig");
const sys = @import("sys.zig");
const dbus = @import("dbus.zig");
const uri_list = @import("uri_list.zig");

pub const portal_name = "org.freedesktop.portal.Desktop";
pub const portal_path = "/org/freedesktop/portal/desktop";
const request_iface = "org.freedesktop.portal.Request";
const chooser_iface = "org.freedesktop.portal.FileChooser";
const open_iface = "org.freedesktop.portal.OpenURI";
const inhibit_iface = "org.freedesktop.portal.Inhibit";
const pnotify_iface = "org.freedesktop.portal.Notification";
const notify_name = "org.freedesktop.Notifications";
const notify_path = "/org/freedesktop/Notifications";
const saver_name = "org.freedesktop.ScreenSaver";
const saver_path = "/org/freedesktop/ScreenSaver";

/// Largest icon file read for a portal notification.
const max_icon_bytes = 4 << 20;

/// Where results go. `push` copies nothing: slices must already live in
/// `arena`, which lasts until the next `Platform.pump`.
pub const Sink = struct {
    ctx: *anyopaque,
    push: *const fn (ctx: *anyopaque, window: types.WindowId, data: types.Event.Data) void,
    arena: *const fn (ctx: *anyopaque) std.mem.Allocator,
};

/// The headless backend's desktop. Requests complete at once with what is
/// set here, and every call is counted so tests can check it.
pub const Fake = struct {
    /// A file dialog answers `accepted` with these paths, or `cancelled`
    /// when there are none.
    paths: []const []const u8 = &.{},
    /// Index of the filter a file dialog reports as chosen.
    filter: ?usize = null,
    open_status: types.ServiceStatus = .accepted,
    /// Notifications fail instead of showing.
    notify_fails: bool = false,
    dialogs: u32 = 0,
    opened: u32 = 0,
    notifications: u32 = 0,
    closed: u32 = 0,
    /// The last parent handle, URI and notification title seen, cut to fit.
    last_parent: Text = .{},
    last_uri: Text = .{},
    last_title: Text = .{},

    pub const Text = struct {
        buf: [256]u8 = undefined,
        len: usize = 0,

        pub fn get(self: *const Text) []const u8 {
            return self.buf[0..self.len];
        }

        fn set(self: *Text, s: []const u8) void {
            self.len = @min(s.len, self.buf.len);
            @memcpy(self.buf[0..self.len], s[0..self.len]);
        }
    };
};

const RequestKind = enum { file_dialog, open, inhibit };

/// An open portal request.
const Request = struct {
    id: u32,
    kind: RequestKind,
    window: types.WindowId,
    /// The object path whose `Response` we listen to.
    path: []u8,
    /// Serial of the method call until its reply arrives.
    serial: u32,
    /// Closed by the application; the result was already reported.
    cancelled: bool = false,
    /// File dialogs: the filter names, to turn `current_filter` into an index.
    filters: [][]u8 = &.{},
    /// Opening: what to hand to `Services.launch` when there is no portal.
    target: ?[:0]u8 = null,

    fn deinit(self: *Request, gpa: std.mem.Allocator) void {
        gpa.free(self.path);
        if (self.target) |t| gpa.free(t);
        for (self.filters) |f| gpa.free(f);
        gpa.free(self.filters);
    }
};

const NoteState = enum {
    /// Waiting for the server's capabilities.
    held,
    /// `Notify` sent, no id yet.
    sent,
    /// On screen with `server_id`.
    shown,
    /// Handed to the portal, which reports no closing.
    portal,
};

const Note = struct {
    id: u32,
    state: NoteState = .held,
    server_id: u32 = 0,
    serial: u32 = 0,
    close_wanted: bool = false,
    /// From `ActivationToken`, used by the next `ActionInvoked`.
    token: ?[]u8 = null,
    /// The notification, copied, while it may still have to be sent.
    copy: ?std.heap.ArenaAllocator = null,
    n: types.Notification = .{ .title = "" },

    fn dropCopy(self: *Note) void {
        if (self.copy) |*a| a.deinit();
        self.copy = null;
        self.n = .{ .title = "" };
    }

    fn deinit(self: *Note, gpa: std.mem.Allocator) void {
        self.dropCopy();
        if (self.token) |t| gpa.free(t);
    }
};

const Caps = enum { unknown, asking, freedesktop, portal };

const InhibitState = enum { asking_portal, portal, asking_saver, saver, failed };

/// One window's inhibition over the bus.
const Inhibitor = struct {
    window: types.WindowId,
    flags: types.Inhibit,
    state: InhibitState,
    /// Portal: the request path. Saver: unused.
    path: []u8 = &.{},
    serial: u32 = 0,
    cookie: u32 = 0,
    reason: []u8,
    /// Released while the call was still open; release when it answers.
    released: bool = false,

    fn deinit(self: *Inhibitor, gpa: std.mem.Allocator) void {
        gpa.free(self.path);
        gpa.free(self.reason);
    }
};

pub const Services = struct {
    gpa: std.mem.Allocator,
    /// `System.bus`; null when there is none or it dropped.
    bus: *?dbus.Connection,
    sink: Sink,
    app_id: []const u8,
    fake: ?Fake = null,
    requests: std.ArrayList(Request) = .empty,
    notes: std.ArrayList(Note) = .empty,
    inhibitors: std.ArrayList(Inhibitor) = .empty,
    caps: Caps = .unknown,
    caps_serial: u32 = 0,
    body_markup: bool = false,
    /// Signals of both notification services are subscribed to.
    note_signals: bool = false,
    /// Inhibit requests get tokens of their own, never reused.
    next_inhibit: u32 = 0,
    /// Opens a link or a path without the portal; whether it could start.
    launch: *const fn (target: [:0]const u8) bool = if (builtin.is_test) launchNothing else xdgOpen,

    pub fn init(gpa: std.mem.Allocator, bus: *?dbus.Connection, sink: Sink, app_id: []const u8, fake: bool) Services {
        return .{ .gpa = gpa, .bus = bus, .sink = sink, .app_id = app_id, .fake = if (fake) .{} else null };
    }

    /// Release what is held on the desktop, then free everything.
    pub fn deinit(self: *Services) void {
        // Calls still unanswered are dropped by the desktop with our connection.
        for (self.inhibitors.items) |*inh| {
            if (inh.state == .portal or inh.state == .saver) self.release(inh);
            inh.deinit(self.gpa);
        }
        self.inhibitors.deinit(self.gpa);
        for (self.requests.items) |*r| {
            if (!r.cancelled) self.closeRequest(r.path);
            r.deinit(self.gpa);
        }
        self.requests.deinit(self.gpa);
        for (self.notes.items) |*n| n.deinit(self.gpa);
        self.notes.deinit(self.gpa);
        if (self.connection()) |b| _ = b.flush() catch {};
        self.* = undefined;
    }

    fn connection(self: *Services) ?*dbus.Connection {
        return if (self.bus.*) |*b| b else null;
    }

    fn emit(self: *Services, window: types.WindowId, data: types.Event.Data) void {
        self.sink.push(self.sink.ctx, window, data);
    }

    fn arena(self: *Services) std.mem.Allocator {
        return self.sink.arena(self.sink.ctx);
    }

    fn fail(self: *Services, kind: RequestKind, id: u32, window: types.WindowId) void {
        switch (kind) {
            .file_dialog => self.emit(window, .{ .file_dialog = .{ .request = id, .status = .failed } }),
            .open => self.emit(window, .{ .open_result = .{ .request = id, .status = .failed } }),
            .inhibit => {},
        }
    }

    // ---- requests ----------------------------------------------------------

    /// The request path the portal will use for `token` (Request docs:
    /// `/org/freedesktop/portal/desktop/request/SENDER/TOKEN`, where SENDER is
    /// the unique name without ':' and with '.' as '_').
    fn requestPath(self: *Services, b: *dbus.Connection, token: []const u8) ![]u8 {
        var sender_buf: [dbus.max_name_len]u8 = undefined;
        const unique = b.uniqueName();
        // A peer-to-peer connection (tests) has no unique name.
        const raw = if (unique.len > 1) unique[1..] else "peer";
        for (raw, 0..) |c, i| sender_buf[i] = if (c == '.') '_' else c;
        return std.fmt.allocPrint(self.gpa, portal_path ++ "/request/{s}/{s}", .{ sender_buf[0..raw.len], token });
    }

    fn responseMatch(path: []const u8) dbus.Match {
        return .{ .sender = portal_name, .path = path, .interface = request_iface, .member = "Response" };
    }

    /// Subscribe to the coming request's `Response`, then leave the
    /// connection's writer to the caller for the call itself. Returns the
    /// path and the token to put in the options.
    fn prepare(self: *Services, b: *dbus.Connection, prefix: []const u8, id: u32, token_buf: []u8) !struct { path: []u8, token: []const u8 } {
        const token = try std.fmt.bufPrint(token_buf, "zer0_{s}{d}", .{ prefix, id });
        const path = try self.requestPath(b, token);
        errdefer self.gpa.free(path);
        try b.addMatch(responseMatch(path));
        return .{ .path = path, .token = token };
    }

    fn findRequest(self: *Services, id: u32) ?usize {
        for (self.requests.items, 0..) |r, i| if (r.id == id) return i;
        return null;
    }

    fn dropRequest(self: *Services, i: usize) void {
        var r = self.requests.orderedRemove(i);
        if (self.connection()) |b| b.removeMatch(responseMatch(r.path)) catch {};
        r.deinit(self.gpa);
    }

    fn closeRequest(self: *Services, path: []const u8) void {
        const b = self.connection() orelse return;
        var h = dbus.methodCall(portal_name, path, request_iface, "Close");
        h.flags.no_reply_expected = true;
        _ = b.send(h) catch {};
    }

    /// Close an open file dialog or open request. It reports `cancelled`
    /// at once. False when no such request is open.
    pub fn cancel(self: *Services, id: u32) bool {
        const i = self.findRequest(id) orelse return false;
        const r = &self.requests.items[i];
        if (r.cancelled or r.kind == .inhibit) return false;
        r.cancelled = true;
        const kind = r.kind;
        const window = r.window;
        // Before the reply the path may still change; close it once known.
        if (r.serial == 0) {
            self.closeRequest(r.path);
            self.dropRequest(i);
        }
        switch (kind) {
            .file_dialog => self.emit(window, .{ .file_dialog = .{ .request = id, .status = .cancelled } }),
            .open => self.emit(window, .{ .open_result = .{ .request = id, .status = .cancelled } }),
            .inhibit => unreachable,
        }
        return true;
    }

    // ---- file dialogs ------------------------------------------------------

    pub fn showFileDialog(self: *Services, id: u32, options: types.FileDialogOptions, parent: []const u8) void {
        if (self.fake) |*f| return self.fakeDialog(f, id, options, parent);
        self.startDialog(id, options, parent) catch self.fail(.file_dialog, id, options.parent);
    }

    fn startDialog(self: *Services, id: u32, options: types.FileDialogOptions, parent: []const u8) !void {
        const b = self.connection() orelse return error.NoBus;
        const filters = try self.gpa.alloc([]u8, options.filters.len);
        var copied: usize = 0;
        errdefer {
            for (filters[0..copied]) |f| self.gpa.free(f);
            self.gpa.free(filters);
        }
        for (options.filters, filters) |src, *dst| {
            dst.* = try self.gpa.dupe(u8, src.name);
            copied += 1;
        }
        var token_buf: [32]u8 = undefined;
        const p = try self.prepare(b, "", id, &token_buf);
        errdefer {
            b.removeMatch(responseMatch(p.path)) catch {};
            self.gpa.free(p.path);
        }
        try self.requests.ensureUnusedCapacity(self.gpa, 1);
        writeFileDialogCall(b.writer(), options, p.token, parent) catch |err| {
            b.writer().reset();
            return err;
        };
        const member = if (options.kind == .save) "SaveFile" else "OpenFile";
        const serial = try b.send(dbus.methodCall(portal_name, portal_path, chooser_iface, member));
        self.requests.appendAssumeCapacity(.{ .id = id, .kind = .file_dialog, .window = options.parent, .path = p.path, .serial = serial, .filters = filters });
    }

    fn fakeDialog(self: *Services, f: *Fake, id: u32, options: types.FileDialogOptions, parent: []const u8) void {
        f.dialogs += 1;
        f.last_parent.set(parent);
        if (f.paths.len == 0) return self.emit(options.parent, .{ .file_dialog = .{ .request = id, .status = .cancelled } });
        const a = self.arena();
        const paths = a.alloc([]const u8, f.paths.len) catch return self.fail(.file_dialog, id, options.parent);
        const uris = a.alloc([]const u8, f.paths.len) catch return self.fail(.file_dialog, id, options.parent);
        for (f.paths, paths, uris) |src, *p, *u| {
            p.* = a.dupe(u8, src) catch return self.fail(.file_dialog, id, options.parent);
            u.* = fileUri(a, src) catch return self.fail(.file_dialog, id, options.parent);
        }
        const filter = if (f.filter) |i| (if (i < options.filters.len) i else null) else options.current_filter;
        const choices = a.alloc(types.FileChoiceValue, options.choices.len) catch return self.fail(.file_dialog, id, options.parent);
        for (options.choices, choices) |c, *v| v.* = .{
            .id = a.dupe(u8, c.id) catch "",
            .value = a.dupe(u8, if (c.initial.len > 0) c.initial else if (c.options.len > 0) c.options[0].id else "false") catch "",
        };
        self.emit(options.parent, .{ .file_dialog = .{ .request = id, .status = .accepted, .paths = paths, .uris = uris, .filter = filter, .choices = choices } });
    }

    fn finishDialog(self: *Services, r: *const Request, code: u32, results: *dbus.Reader) void {
        const status: types.ServiceStatus = switch (code) {
            0 => .accepted,
            1 => .cancelled,
            else => .failed,
        };
        if (status != .accepted) return self.emit(r.window, .{ .file_dialog = .{ .request = r.id, .status = status } });
        var out: types.FileDialogResult = .{ .request = r.id, .status = .accepted };
        readDialogResults(self.arena(), results, r.filters, &out) catch return self.fail(.file_dialog, r.id, r.window);
        self.emit(r.window, .{ .file_dialog = out });
    }

    // ---- opening -----------------------------------------------------------

    pub fn openUri(self: *Services, id: u32, window: types.WindowId, uri: []const u8, parent: []const u8) void {
        if (self.fake) |*f| return self.fakeOpen(f, id, window, uri, parent);
        // Also keeps a link from being read as an option of `xdg-open`.
        if (uri.len == 0 or !std.ascii.isAlphabetic(uri[0])) return self.fail(.open, id, window);
        const target = self.gpa.dupeSentinel(u8, uri, 0) catch return self.fail(.open, id, window);
        self.openTarget(id, window, parent, .{ .uri = uri }, target);
    }

    /// Open a local file or folder, or show it in its folder. The portal
    /// takes a descriptor rather than a path, so sandboxed and unsandboxed
    /// apps work the same way.
    pub fn openPath(self: *Services, id: u32, window: types.WindowId, path: []const u8, how: types.OpenHow, parent: []const u8) void {
        if (self.fake) |*f| return self.fakeOpen(f, id, window, path, parent);
        var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
        const z = std.fmt.bufPrintSentinel(&buf, "{s}", .{path}, 0) catch return self.fail(.open, id, window);
        const fd = open(z.ptr, O_PATH | sys.O_CLOEXEC);
        if (fd < 0) return self.fail(.open, id, window);
        defer sys.closeFd(fd);
        // `xdg-open` cannot select an item, so it shows the folder around it.
        const shown = if (how == .open) path else std.fs.path.dirname(path) orelse ".";
        const target = std.fmt.allocPrintSentinel(self.gpa, "{s}{s}", .{ if (shown[0] == '/') "" else "./", shown }, 0) catch return self.fail(.open, id, window);
        self.openTarget(id, window, parent, .{ .fd = .{ .fd = fd, .how = how } }, target);
    }

    /// Ask the portal, or `launch` when there is no session bus. Takes `target`.
    fn openTarget(self: *Services, id: u32, window: types.WindowId, parent: []const u8, what: OpenTarget, target: [:0]u8) void {
        self.startOpen(id, window, parent, what, target) catch {
            self.launchTarget(id, window, target);
            self.gpa.free(target);
        };
    }

    fn launchTarget(self: *Services, id: u32, window: types.WindowId, target: [:0]const u8) void {
        self.emit(window, .{ .open_result = .{ .request = id, .status = if (self.launch(target)) .accepted else .failed } });
    }

    const OpenTarget = union(enum) {
        uri: []const u8,
        fd: struct { fd: sys.fd_t, how: types.OpenHow },
    };

    fn startOpen(self: *Services, id: u32, window: types.WindowId, parent: []const u8, what: OpenTarget, target: [:0]u8) !void {
        const b = self.connection() orelse return error.NoBus;
        var token_buf: [32]u8 = undefined;
        const p = try self.prepare(b, "", id, &token_buf);
        errdefer {
            b.removeMatch(responseMatch(p.path)) catch {};
            self.gpa.free(p.path);
        }
        try self.requests.ensureUnusedCapacity(self.gpa, 1);
        const w = b.writer();
        errdefer w.reset();
        try w.put(parent);
        const serial = switch (what) {
            .uri => |uri| blk: {
                try w.put(uri);
                try writeOptions(w, .{ .handle_token = p.token });
                break :blk try b.send(dbus.methodCall(portal_name, portal_path, open_iface, "OpenURI"));
            },
            .fd => |t| blk: {
                try w.put(dbus.UnixFd{ .index = 0 });
                try writeOptions(w, .{ .handle_token = p.token });
                const member = if (t.how == .open) "OpenFile" else "OpenDirectory";
                break :blk try b.sendFds(dbus.methodCall(portal_name, portal_path, open_iface, member), &.{t.fd});
            },
        };
        self.requests.appendAssumeCapacity(.{ .id = id, .kind = .open, .window = window, .path = p.path, .serial = serial, .target = target });
    }

    fn fakeOpen(self: *Services, f: *Fake, id: u32, window: types.WindowId, what: []const u8, parent: []const u8) void {
        f.opened += 1;
        f.last_uri.set(what);
        f.last_parent.set(parent);
        self.emit(window, .{ .open_result = .{ .request = id, .status = f.open_status } });
    }

    // ---- notifications -----------------------------------------------------

    pub fn notify(self: *Services, id: u32, n: types.Notification) void {
        if (self.fake) |*f| {
            f.notifications += 1;
            f.last_title.set(n.title);
            if (f.notify_fails) self.emit(.none, .{ .notification = .{ .id = id, .kind = .failed } });
            return;
        }
        self.queueNote(id, n) catch self.emit(.none, .{ .notification = .{ .id = id, .kind = .failed } });
    }

    fn queueNote(self: *Services, id: u32, n: types.Notification) !void {
        const b = self.connection() orelse return error.NoBus;
        try self.notes.ensureUnusedCapacity(self.gpa, 1);
        var note: Note = .{ .id = id, .copy = .init(self.gpa) };
        errdefer note.deinit(self.gpa);
        note.n = try copyNotification(note.copy.?.allocator(), n);
        if (!self.note_signals) try self.subscribeNotes(b);
        if (self.caps == .unknown) {
            self.caps_serial = try b.send(dbus.methodCall(notify_name, notify_path, notify_name, "GetCapabilities"));
            self.caps = .asking;
        }
        self.notes.appendAssumeCapacity(note);
        const added = &self.notes.items[self.notes.items.len - 1];
        switch (self.caps) {
            .unknown, .asking => {},
            .freedesktop => try self.sendNote(added),
            .portal => try self.sendPortalNote(added),
        }
    }

    fn subscribeNotes(self: *Services, b: *dbus.Connection) !void {
        for ([_][]const u8{ "ActionInvoked", "NotificationClosed", "ActivationToken" }) |member| {
            try b.addMatch(.{ .sender = notify_name, .path = notify_path, .interface = notify_name, .member = member });
        }
        try b.addMatch(.{ .sender = portal_name, .path = portal_path, .interface = pnotify_iface, .member = "ActionInvoked" });
        self.note_signals = true;
    }

    fn findNote(self: *Services, id: u32) ?usize {
        for (self.notes.items, 0..) |n, i| if (n.id == id) return i;
        return null;
    }

    fn removeNote(self: *Services, i: usize) void {
        var n = self.notes.orderedRemove(i);
        n.deinit(self.gpa);
    }

    /// `Notify` (`susssasa{sv}i`), escaping the body when the server reads
    /// markup.
    fn sendNote(self: *Services, note: *Note) !void {
        const b = self.connection() orelse return error.NoBus;
        const w = b.writer();
        errdefer w.reset();
        try writeNotify(w, self.gpa, self.app_id, note.n, self.body_markup);
        note.serial = try b.send(dbus.methodCall(notify_name, notify_path, notify_name, "Notify"));
        note.state = .sent;
    }

    fn sendPortalNote(self: *Services, note: *Note) !void {
        const b = self.connection() orelse return error.NoBus;
        var icon: ?[]u8 = null;
        defer if (icon) |bytes| self.gpa.free(bytes);
        if (note.n.icon) |path| if (path.len > 0 and path[0] == '/') {
            icon = readFile(self.gpa, path, max_icon_bytes) catch null;
        };
        var id_buf: [48]u8 = undefined;
        const w = b.writer();
        errdefer w.reset();
        try writePortalNotification(w, portalNoteId(&id_buf, note.id), note.n, icon);
        note.serial = try b.send(dbus.methodCall(portal_name, portal_path, pnotify_iface, "AddNotification"));
        note.state = .portal;
        note.dropCopy();
    }

    /// Take a notification down. Its `.closed` event follows, from the
    /// server or, where none will come, from here.
    pub fn closeNotification(self: *Services, id: u32) void {
        if (self.fake) |*f| {
            f.closed += 1;
            return self.emit(.none, .{ .notification = .{ .id = id, .kind = .closed, .reason = .closed_by_app } });
        }
        const i = self.findNote(id) orelse return;
        const note = &self.notes.items[i];
        switch (note.state) {
            .held => {
                self.removeNote(i);
                self.emit(.none, .{ .notification = .{ .id = id, .kind = .closed, .reason = .closed_by_app } });
            },
            .sent => note.close_wanted = true,
            .shown => if (self.connection()) |b| {
                _ = b.sendArgs(dbus.methodCall(notify_name, notify_path, notify_name, "CloseNotification"), .{note.server_id}) catch {};
            },
            .portal => {
                if (self.connection()) |b| {
                    var id_buf: [48]u8 = undefined;
                    var h = dbus.methodCall(portal_name, portal_path, pnotify_iface, "RemoveNotification");
                    h.flags.no_reply_expected = true;
                    _ = b.sendArgs(h, .{portalNoteId(&id_buf, id)}) catch {};
                }
                self.removeNote(i);
                self.emit(.none, .{ .notification = .{ .id = id, .kind = .closed, .reason = .closed_by_app } });
            },
        }
    }

    /// The capabilities answered: send what waited, to this server or, when
    /// it does not exist, to the portal.
    fn capsAnswered(self: *Services, m: *const dbus.Message) void {
        self.caps_serial = 0;
        if (m.kind == .method_return) {
            self.caps = .freedesktop;
            var r = m.reader();
            if (r.array()) |caps| {
                var list = caps;
                while (list.more()) {
                    const c = list.string() catch break;
                    if (std.mem.eql(u8, c, "body-markup")) self.body_markup = true;
                }
            } else |_| {}
        } else self.caps = .portal;
        var i: usize = 0;
        while (i < self.notes.items.len) {
            const note = &self.notes.items[i];
            if (note.state != .held) {
                i += 1;
                continue;
            }
            const sent = if (self.caps == .freedesktop) self.sendNote(note) else self.sendPortalNote(note);
            if (sent) |_| i += 1 else |_| {
                const id = note.id;
                self.removeNote(i);
                self.emit(.none, .{ .notification = .{ .id = id, .kind = .failed } });
            }
        }
    }

    fn noteAnswered(self: *Services, i: usize, m: *const dbus.Message) void {
        const note = &self.notes.items[i];
        note.serial = 0;
        if (note.state == .portal) {
            // AddNotification has no result; only an error matters.
            if (m.kind == .error_reply) {
                const id = note.id;
                self.removeNote(i);
                self.emit(.none, .{ .notification = .{ .id = id, .kind = .failed } });
            }
            return;
        }
        if (m.kind == .method_return) {
            var r = m.reader();
            note.server_id = r.uint32() catch 0;
            note.state = .shown;
            note.dropCopy();
            if (note.close_wanted) if (self.connection()) |b| {
                _ = b.sendArgs(dbus.methodCall(notify_name, notify_path, notify_name, "CloseNotification"), .{note.server_id}) catch {};
            };
            return;
        }
        // The server went away between the capabilities and now.
        if (isMissingService(m) and note.copy != null and !note.close_wanted) {
            self.caps = .portal;
            if (self.sendPortalNote(note)) |_| return else |_| {}
        }
        const id = note.id;
        const closed = note.close_wanted;
        self.removeNote(i);
        self.emit(.none, .{ .notification = if (closed)
            .{ .id = id, .kind = .closed, .reason = .closed_by_app }
        else
            .{ .id = id, .kind = .failed } });
    }

    fn noteSignal(self: *Services, m: *const dbus.Message) bool {
        var r = m.reader();
        if (m.isSignal(notify_name, "ActivationToken")) {
            const server_id = r.uint32() catch return true;
            const token = r.string() catch return true;
            for (self.notes.items) |*n| if (n.state == .shown and n.server_id == server_id) {
                if (n.token) |t| self.gpa.free(t);
                n.token = self.gpa.dupe(u8, token) catch null;
            };
            return true;
        }
        if (m.isSignal(notify_name, "ActionInvoked")) {
            const server_id = r.uint32() catch return true;
            const action = r.string() catch return true;
            for (self.notes.items) |*n| if (n.state == .shown and n.server_id == server_id) {
                const a = self.arena();
                const token: ?[]const u8 = if (n.token) |t| a.dupe(u8, t) catch null else null;
                if (n.token) |t| self.gpa.free(t);
                n.token = null;
                self.emit(.none, .{ .notification = .{ .id = n.id, .kind = .activated, .action = a.dupe(u8, action) catch "", .activation_token = token } });
                break;
            };
            return true;
        }
        if (m.isSignal(notify_name, "NotificationClosed")) {
            const server_id = r.uint32() catch return true;
            const reason: types.NotificationCloseReason = switch (r.uint32() catch 4) {
                1 => .expired,
                2 => .dismissed,
                3 => .closed_by_app,
                else => .unknown,
            };
            for (self.notes.items, 0..) |n, i| if (n.state == .shown and n.server_id == server_id) {
                const id = n.id;
                self.removeNote(i);
                self.emit(.none, .{ .notification = .{ .id = id, .kind = .closed, .reason = reason } });
                break;
            };
            return true;
        }
        if (m.isSignal(pnotify_iface, "ActionInvoked")) {
            const sid = r.string() catch return true;
            const action = r.string() catch return true;
            const id = parsePortalNoteId(sid) orelse return true;
            const i = self.findNote(id) orelse return true;
            if (self.notes.items[i].state != .portal) return true;
            const a = self.arena();
            const token = readPortalToken(a, &r);
            self.emit(.none, .{ .notification = .{ .id = id, .kind = .activated, .action = a.dupe(u8, action) catch "", .activation_token = token } });
            return true;
        }
        return false;
    }

    /// Fake desktop only: report a click on a notification.
    pub fn fakeActivate(self: *Services, id: u32, action: []const u8, token: ?[]const u8) void {
        const a = self.arena();
        self.emit(.none, .{ .notification = .{
            .id = id,
            .kind = .activated,
            .action = a.dupe(u8, action) catch "",
            .activation_token = if (token) |t| a.dupe(u8, t) catch null else null,
        } });
    }

    // ---- inhibiting --------------------------------------------------------

    /// Hold `flags` for `window` over the bus, replacing what it held.
    pub fn setInhibit(self: *Services, window: types.WindowId, flags: types.Inhibit, reason: []const u8, parent: []const u8) void {
        if (self.findInhibitor(window)) |i| {
            const cur = &self.inhibitors.items[i];
            if (cur.flags.eql(flags) and std.mem.eql(u8, cur.reason, reason) and cur.state != .failed) return;
            self.retire(self.inhibitors.orderedRemove(i));
        }
        if (!flags.any()) return;
        if (self.fake != null) {
            const copy = self.gpa.dupe(u8, reason) catch return;
            self.inhibitors.append(self.gpa, .{ .window = window, .flags = flags, .state = .portal, .reason = copy }) catch self.gpa.free(copy);
            return;
        }
        var inh: Inhibitor = .{ .window = window, .flags = flags, .state = .failed, .reason = self.gpa.dupe(u8, reason) catch return };
        self.startInhibit(&inh, parent) catch {
            if (flags.idle) self.startSaver(&inh) catch {};
        };
        self.inhibitors.append(self.gpa, inh) catch self.retire(inh);
    }

    /// What is actually held for `window`.
    pub fn inhibited(self: *const Services, window: types.WindowId) types.Inhibit {
        for (self.inhibitors.items) |inh| if (inh.window == window) return switch (inh.state) {
            .portal => inh.flags,
            .saver => .{ .idle = true },
            else => .{},
        };
        return .{};
    }

    fn findInhibitor(self: *const Services, window: types.WindowId) ?usize {
        for (self.inhibitors.items, 0..) |inh, i| if (inh.window == window) return i;
        return null;
    }

    fn startInhibit(self: *Services, inh: *Inhibitor, parent: []const u8) !void {
        const b = self.connection() orelse return error.NoBus;
        var token_buf: [32]u8 = undefined;
        self.next_inhibit +%= 1;
        const p = try self.prepare(b, "i", self.next_inhibit, &token_buf);
        errdefer {
            b.removeMatch(responseMatch(p.path)) catch {};
            self.gpa.free(p.path);
        }
        const w = b.writer();
        errdefer w.reset();
        try w.args(.{ parent, inh.flags.portalFlags() });
        try writeOptions(w, .{ .handle_token = p.token, .reason = inh.reason });
        inh.serial = try b.send(dbus.methodCall(portal_name, portal_path, inhibit_iface, "Inhibit"));
        inh.path = p.path;
        inh.state = .asking_portal;
    }

    fn startSaver(self: *Services, inh: *Inhibitor) !void {
        const b = self.connection() orelse return error.NoBus;
        inh.serial = try b.sendArgs(dbus.methodCall(saver_name, saver_path, saver_name, "Inhibit"), .{ self.app_id, inh.reason });
        inh.state = .asking_saver;
    }

    /// Give up an inhibitor taken out of the list. One whose call is still
    /// open stays as a stub until the answer says what to release.
    fn retire(self: *Services, inh: Inhibitor) void {
        var gone = inh;
        switch (gone.state) {
            .asking_portal, .asking_saver => {
                gone.window = .none;
                gone.released = true;
                // Closing a request before the portal made it would be lost,
                // and the cookie is not known yet.
                self.inhibitors.append(self.gpa, gone) catch gone.deinit(self.gpa);
            },
            else => {
                self.release(&gone);
                gone.deinit(self.gpa);
            },
        }
    }

    /// Let go of what an answered inhibitor holds.
    fn release(self: *Services, inh: *Inhibitor) void {
        const b = self.connection() orelse return;
        switch (inh.state) {
            .portal => {
                self.closeRequest(inh.path);
                b.removeMatch(responseMatch(inh.path)) catch {};
            },
            .saver => {
                var h = dbus.methodCall(saver_name, saver_path, saver_name, "UnInhibit");
                h.flags.no_reply_expected = true;
                _ = b.sendArgs(h, .{inh.cookie}) catch {};
            },
            .asking_portal, .asking_saver, .failed => {},
        }
    }

    fn inhibitAnswered(self: *Services, i: usize, m: *const dbus.Message) void {
        const inh = &self.inhibitors.items[i];
        inh.serial = 0;
        const ok = m.kind == .method_return;
        var r = m.reader();
        switch (inh.state) {
            .asking_portal => if (ok) {
                const path = r.objectPath() catch inh.path;
                if (!std.mem.eql(u8, path, inh.path)) self.movePath(&inh.path, path);
                inh.state = .portal;
            } else if (inh.released) {
                inh.state = .failed;
            } else return self.inhibitFallback(i),
            .asking_saver => if (ok) {
                inh.cookie = r.uint32() catch 0;
                inh.state = .saver;
            } else {
                inh.state = .failed;
            },
            else => return,
        }
        if (inh.released) {
            var gone = self.inhibitors.orderedRemove(i);
            self.release(&gone);
            gone.deinit(self.gpa);
        }
    }

    /// The portal refused or is missing: idle can still go to the screen
    /// saver interface.
    fn inhibitFallback(self: *Services, i: usize) void {
        const inh = &self.inhibitors.items[i];
        if (self.connection()) |b| b.removeMatch(responseMatch(inh.path)) catch {};
        self.gpa.free(inh.path);
        inh.path = &.{};
        inh.state = .failed;
        if (inh.flags.idle) self.startSaver(inh) catch {};
    }

    /// Point a subscription at the path a reply named.
    fn movePath(self: *Services, path: *[]u8, new: []const u8) void {
        const copy = self.gpa.dupe(u8, new) catch return;
        if (self.connection()) |b| {
            b.removeMatch(responseMatch(path.*)) catch {};
            b.addMatch(responseMatch(copy)) catch {};
        }
        self.gpa.free(path.*);
        path.* = copy;
    }

    // ---- incoming ----------------------------------------------------------

    /// Take a message `System` did not use. True when it was ours.
    pub fn handle(self: *Services, m: *const dbus.Message) bool {
        switch (m.kind) {
            .method_return, .error_reply => return self.reply(m),
            .signal => {
                if (m.isSignal(request_iface, "Response")) return self.response(m);
                return self.noteSignal(m);
            },
            else => return false,
        }
    }

    fn reply(self: *Services, m: *const dbus.Message) bool {
        if (self.caps_serial != 0 and m.isReplyTo(self.caps_serial)) {
            self.capsAnswered(m);
            return true;
        }
        for (self.requests.items, 0..) |*r, i| if (r.serial != 0 and m.isReplyTo(r.serial)) {
            r.serial = 0;
            if (m.kind == .error_reply) {
                const kind = r.kind;
                const id = r.id;
                const window = r.window;
                const cancelled = r.cancelled;
                const target = r.target;
                r.target = null;
                defer if (target) |t| self.gpa.free(t);
                self.dropRequest(i);
                if (cancelled) return true;
                if (target != null and isMissing(m)) self.launchTarget(id, window, target.?) else self.fail(kind, id, window);
                return true;
            }
            var rd = m.reader();
            if (rd.objectPath()) |path| {
                if (!std.mem.eql(u8, path, r.path)) self.movePath(&r.path, path);
            } else |_| {}
            if (r.cancelled) {
                self.closeRequest(r.path);
                self.dropRequest(i);
            }
            return true;
        };
        for (self.notes.items, 0..) |n, i| if (n.serial != 0 and m.isReplyTo(n.serial)) {
            self.noteAnswered(i, m);
            return true;
        };
        for (self.inhibitors.items, 0..) |inh, i| if (inh.serial != 0 and m.isReplyTo(inh.serial)) {
            self.inhibitAnswered(i, m);
            return true;
        };
        return false;
    }

    fn response(self: *Services, m: *const dbus.Message) bool {
        const path = m.path orelse return false;
        var r = m.reader();
        const code = r.uint32() catch 2;
        for (self.requests.items, 0..) |*req, i| if (std.mem.eql(u8, req.path, path)) {
            if (!req.cancelled) switch (req.kind) {
                .file_dialog => self.finishDialog(req, code, &r),
                .open => self.emit(req.window, .{ .open_result = .{ .request = req.id, .status = switch (code) {
                    0 => .accepted,
                    1 => .cancelled,
                    else => .failed,
                } } }),
                .inhibit => unreachable,
            };
            self.dropRequest(i);
            return true;
        };
        for (self.inhibitors.items, 0..) |inh, i| if (inh.path.len > 0 and std.mem.eql(u8, inh.path, path)) {
            // A response to Inhibit means it ended or was refused.
            if (code != 0) {
                if (inh.released) {
                    var gone = self.inhibitors.orderedRemove(i);
                    gone.deinit(self.gpa);
                } else self.inhibitFallback(i);
            }
            return true;
        };
        return false;
    }

    /// The bus is gone: everything open fails, and nothing is held any more.
    pub fn dropped(self: *Services) void {
        while (self.requests.items.len > 0) {
            var r = self.requests.orderedRemove(0);
            if (!r.cancelled) self.fail(r.kind, r.id, r.window);
            r.deinit(self.gpa);
        }
        while (self.notes.items.len > 0) {
            var n = self.notes.orderedRemove(0);
            const shown = n.state == .shown or n.state == .portal;
            self.emit(.none, .{ .notification = if (shown)
                .{ .id = n.id, .kind = .closed, .reason = .unknown }
            else
                .{ .id = n.id, .kind = .failed } });
            n.deinit(self.gpa);
        }
        for (self.inhibitors.items) |*inh| inh.state = .failed;
        self.caps = .unknown;
        self.caps_serial = 0;
        self.note_signals = false;
    }
};

// ---- marshalling -----------------------------------------------------------

/// An `a{sv}` from the fields of `options`; null fields are left out.
/// Strings go as `s`, booleans as `b`, integers as `u`.
pub fn writeOptions(w: *dbus.Writer, options: anytype) dbus.EncodeError!void {
    try w.beginArray("{sv}");
    inline for (@typeInfo(@TypeOf(options)).@"struct".field_names) |name| {
        try putOption(w, name, @field(options, name));
    }
    try w.endArray();
}

fn putOption(w: *dbus.Writer, key: []const u8, value: anytype) dbus.EncodeError!void {
    const T = @TypeOf(value);
    switch (@typeInfo(T)) {
        .optional => if (value) |v| try putOption(w, key, v),
        .bool => try w.put(dbus.DictEntry([]const u8, dbus.Variant(bool)){ .key = key, .value = .{ .value = value } }),
        .int, .comptime_int => try w.put(dbus.DictEntry([]const u8, dbus.Variant(u32)){ .key = key, .value = .{ .value = @intCast(value) } }),
        else => try w.put(dbus.DictEntry([]const u8, dbus.Variant([]const u8)){ .key = key, .value = .{ .value = value } }),
    }
}

/// `a(us)` inside a filter: 0 for a glob, 1 for a MIME type.
fn writeFilter(w: *dbus.Writer, f: types.FileFilter) dbus.EncodeError!void {
    try w.beginStruct();
    try w.string(f.name);
    try w.beginArray("(us)");
    for (f.globs) |g| try w.put(.{ @as(u32, 0), g });
    for (f.mimes) |m| try w.put(.{ @as(u32, 1), m });
    try w.endArray();
    try w.endStruct();
}

/// A path as the portal's `ay`: the bytes and a closing NUL.
fn writePathBytes(w: *dbus.Writer, key: []const u8, path: []const u8) dbus.EncodeError!void {
    try w.beginDictEntry();
    try w.string(key);
    try w.beginVariant("ay");
    try w.beginArray("y");
    for (path) |c| try w.byte(c);
    try w.byte(0);
    try w.endArray();
    try w.endVariant();
    try w.endDictEntry();
}

/// The body of `FileChooser.OpenFile` or `SaveFile`: `ssa{sv}`.
pub fn writeFileDialogCall(w: *dbus.Writer, o: types.FileDialogOptions, token: []const u8, parent: []const u8) dbus.EncodeError!void {
    try w.args(.{ parent, o.title });
    try w.beginArray("{sv}");
    try putOption(w, "handle_token", token);
    try putOption(w, "accept_label", o.accept_label);
    try putOption(w, "modal", o.modal);
    if (o.kind != .save) try putOption(w, "multiple", o.multiple);
    if (o.kind == .folder) try putOption(w, "directory", true);
    if (o.filters.len > 0) {
        try w.beginDictEntry();
        try w.string("filters");
        try w.beginVariant("a(sa(us))");
        try w.beginArray("(sa(us))");
        for (o.filters) |f| try writeFilter(w, f);
        try w.endArray();
        try w.endVariant();
        try w.endDictEntry();
    }
    if (o.current_filter) |i| if (i < o.filters.len) {
        try w.beginDictEntry();
        try w.string("current_filter");
        try w.beginVariant("(sa(us))");
        try writeFilter(w, o.filters[i]);
        try w.endVariant();
        try w.endDictEntry();
    };
    if (o.choices.len > 0) {
        try w.beginDictEntry();
        try w.string("choices");
        try w.beginVariant("a(ssa(ss)s)");
        try w.beginArray("(ssa(ss)s)");
        for (o.choices) |c| {
            try w.beginStruct();
            try w.string(c.id);
            try w.string(c.label);
            try w.beginArray("(ss)");
            for (c.options) |opt| try w.put(.{ opt.id, opt.label });
            try w.endArray();
            try w.string(c.initial);
            try w.endStruct();
        }
        try w.endArray();
        try w.endVariant();
        try w.endDictEntry();
    }
    if (o.folder) |f| try writePathBytes(w, "current_folder", f);
    if (o.kind == .save) {
        try putOption(w, "current_name", o.file_name);
        if (o.file) |f| try writePathBytes(w, "current_file", f);
    }
    try w.endArray();
}

/// Read a `Response`'s results (`a{sv}`, the reader positioned at it) into
/// `out`, with every slice in `a`.
pub fn readDialogResults(a: std.mem.Allocator, r: *dbus.Reader, filter_names: []const []const u8, out: *types.FileDialogResult) !void {
    var dict = try r.array();
    while (dict.more()) {
        var e = try dict.dictEntry();
        const key = try e.string();
        var v = try e.variant();
        if (std.mem.eql(u8, key, "uris") and std.mem.eql(u8, v.sig, "as")) {
            var list = try v.array();
            var uris: std.ArrayList([]const u8) = .empty;
            var joined: std.ArrayList(u8) = .empty;
            while (list.more()) {
                const u = try a.dupe(u8, try list.string());
                try uris.append(a, u);
                try joined.appendSlice(a, u);
                try joined.appendSlice(a, "\r\n");
            }
            out.uris = uris.items;
            out.paths = (try uri_list.parse(a, joined.items)).paths;
        } else if (std.mem.eql(u8, key, "choices") and std.mem.eql(u8, v.sig, "a(ss)")) {
            var list = try v.array();
            var choices: std.ArrayList(types.FileChoiceValue) = .empty;
            while (list.more()) {
                var pair = try list.structure();
                try choices.append(a, .{ .id = try a.dupe(u8, try pair.string()), .value = try a.dupe(u8, try pair.string()) });
            }
            out.choices = choices.items;
        } else if (std.mem.eql(u8, key, "current_filter") and std.mem.eql(u8, v.sig, "(sa(us))")) {
            var f = try v.structure();
            const name = try f.string();
            for (filter_names, 0..) |n, i| if (std.mem.eql(u8, n, name)) {
                out.filter = i;
                break;
            };
        }
    }
}

/// Escape `<`, `>` and `&` for servers with `body-markup`.
pub fn escapeMarkup(a: std.mem.Allocator, s: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    for (s) |c| switch (c) {
        '<' => try out.appendSlice(a, "&lt;"),
        '>' => try out.appendSlice(a, "&gt;"),
        '&' => try out.appendSlice(a, "&amp;"),
        else => try out.append(a, c),
    };
    return out.items;
}

/// `Notify(app_name, replaces_id, app_icon, summary, body, actions, hints,
/// expire_timeout)`, signature `susssasa{sv}i`.
pub fn writeNotify(w: *dbus.Writer, scratch: std.mem.Allocator, app_id: []const u8, n: types.Notification, markup: bool) !void {
    var heap: std.heap.ArenaAllocator = .init(scratch);
    defer heap.deinit();
    const body = if (markup) try escapeMarkup(heap.allocator(), n.body) else n.body;
    try w.args(.{ app_id, @as(u32, 0), n.icon orelse "", n.title, body });
    try w.beginArray("s");
    if (n.default_action) try w.args(.{ "default", "" });
    for (n.buttons) |btn| try w.args(.{ btn.id, btn.label });
    try w.endArray();
    try w.beginArray("{sv}");
    try w.put(dbus.DictEntry([]const u8, dbus.Variant(u8)){ .key = "urgency", .value = .{ .value = @backingInt(n.urgency) } });
    if (n.category) |c| try putOption(w, "category", c);
    try putOption(w, "desktop-entry", app_id);
    try w.endArray();
    try w.put(if (n.timeout_ms) |ms| std.math.lossyCast(i32, ms) else @as(i32, -1));
}

/// `AddNotification(id, notification)`, signature `sa{sv}`. An icon is a
/// themed name, or the bytes of an image file when `icon_bytes` is given.
pub fn writePortalNotification(w: *dbus.Writer, id: []const u8, n: types.Notification, icon_bytes: ?[]const u8) !void {
    try w.put(id);
    try w.beginArray("{sv}");
    try putOption(w, "title", n.title);
    if (n.body.len > 0) try putOption(w, "body", n.body);
    try putOption(w, "priority", switch (n.urgency) {
        .low => "low",
        .normal => "normal",
        .critical => "urgent",
    });
    if (n.default_action) try putOption(w, "default-action", "default");
    if (n.icon) |icon| if (icon.len > 0) {
        try w.beginDictEntry();
        try w.string("icon");
        try w.beginVariant("(sv)");
        try w.beginStruct();
        if (icon_bytes) |bytes| {
            try w.string("bytes");
            try w.beginVariant("ay");
            try w.byteArray(bytes);
            try w.endVariant();
        } else {
            try w.string("themed");
            try w.beginVariant("as");
            try w.beginArray("s");
            try w.string(icon);
            try w.endArray();
            try w.endVariant();
        }
        try w.endStruct();
        try w.endVariant();
        try w.endDictEntry();
    };
    if (n.buttons.len > 0) {
        try w.beginDictEntry();
        try w.string("buttons");
        try w.beginVariant("aa{sv}");
        try w.beginArray("a{sv}");
        for (n.buttons) |btn| try writeOptions(w, .{ .label = btn.label, .action = btn.id });
        try w.endArray();
        try w.endVariant();
        try w.endDictEntry();
    }
    try w.endArray();
}

/// Portal notification ids carry the process id, since the portal keeps
/// one namespace per application, not per process.
fn portalNoteId(buf: []u8, id: u32) []const u8 {
    return std.fmt.bufPrint(buf, "zer0-{d}-{d}", .{ std.c.getpid(), id }) catch unreachable;
}

fn parsePortalNoteId(s: []const u8) ?u32 {
    var buf: [48]u8 = undefined;
    const prefix = std.fmt.bufPrint(&buf, "zer0-{d}-", .{std.c.getpid()}) catch return null;
    if (!std.mem.startsWith(u8, s, prefix)) return null;
    return std.fmt.parseInt(u32, s[prefix.len..], 10) catch null;
}

/// The activation token in a portal `ActionInvoked` parameter (`av`): since
/// version 2 its last element is the platform data, an `a{sv}` with
/// `activation-token`.
fn readPortalToken(a: std.mem.Allocator, r: *dbus.Reader) ?[]const u8 {
    var params = r.array() catch return null;
    var found: ?[]const u8 = null;
    while (params.more()) {
        var v = params.variant() catch return found;
        if (!std.mem.eql(u8, v.sig, "a{sv}")) continue;
        var dict = v.array() catch continue;
        while (dict.more()) {
            var e = dict.dictEntry() catch break;
            const key = e.string() catch break;
            var val = e.variant() catch break;
            if (std.mem.eql(u8, key, "activation-token") and val.peek() == 's') {
                found = a.dupe(u8, val.string() catch continue) catch null;
            }
        }
    }
    return found;
}

fn isMissingService(m: *const dbus.Message) bool {
    const name = m.error_name orelse return false;
    return std.mem.eql(u8, name, "org.freedesktop.DBus.Error.ServiceUnknown") or
        std.mem.eql(u8, name, "org.freedesktop.DBus.Error.NameHasNoOwner") or
        std.mem.eql(u8, name, "org.freedesktop.DBus.Error.UnknownMethod");
}

/// Copy a notification and every string in it into `a`.
fn copyNotification(a: std.mem.Allocator, n: types.Notification) !types.Notification {
    var out = n;
    out.title = try a.dupe(u8, n.title);
    out.body = try a.dupe(u8, n.body);
    if (n.icon) |s| out.icon = try a.dupe(u8, s);
    if (n.category) |s| out.category = try a.dupe(u8, s);
    const buttons = try a.alloc(types.NotificationButton, n.buttons.len);
    for (n.buttons, buttons) |src, *dst| dst.* = .{ .id = try a.dupe(u8, src.id), .label = try a.dupe(u8, src.label) };
    out.buttons = buttons;
    return out;
}

/// `file://` and the path, percent-encoding what a URI may not hold.
pub fn fileUri(a: std.mem.Allocator, path: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, "file://");
    for (path) |c| {
        const plain = std.ascii.isAlphanumeric(c) or std.mem.indexOfScalar(u8, "/-._~!$&'()*+,;=:@", c) != null;
        if (plain) try out.append(a, c) else try out.print(a, "%{X:0>2}", .{c});
    }
    return out.items;
}

/// The error says nobody offers the call, not that someone refused it.
fn isMissing(m: *const dbus.Message) bool {
    const name = m.error_name orelse return false;
    const prefix = "org.freedesktop.DBus.Error.";
    if (!std.mem.startsWith(u8, name, prefix)) return false;
    for ([_][]const u8{ "ServiceUnknown", "NameHasNoOwner", "UnknownObject", "UnknownInterface", "UnknownMethod", "Spawn." }) |e| {
        if (std.mem.startsWith(u8, name[prefix.len..], e)) return true;
    }
    return false;
}

fn launchNothing(_: [:0]const u8) bool {
    return false;
}

extern "c" fn posix_spawnp(pid: *std.c.pid_t, file: [*:0]const u8, actions: ?*const anyopaque, attr: ?*const anyopaque, argv: [*:null]const ?[*:0]const u8, envp: [*:null]const ?[*:0]const u8) c_int;
extern "c" fn waitpid(pid: std.c.pid_t, status: *c_int, options: c_int) std.c.pid_t;

/// `xdg-open target` in the background. The shell in between leaves at once,
/// so there is no child to look after; the target is an argument to it and
/// never part of the script.
fn xdgOpen(target: [:0]const u8) bool {
    const script = "command -v xdg-open >/dev/null 2>&1 || exit 1; xdg-open \"$1\" </dev/null >/dev/null 2>&1 &";
    const argv = [_:null]?[*:0]const u8{ "sh", "-c", script, "sh", target.ptr };
    var pid: std.c.pid_t = 0;
    if (posix_spawnp(&pid, "sh", null, null, &argv, std.c.environ) != 0) return false;
    var status: c_int = 0;
    while (waitpid(pid, &status, 0) < 0) {
        // Someone else collected it (an app that ignores SIGCHLD).
        if (std.c.errno(@as(c_int, -1)) != .INTR) return true;
    }
    return status == 0;
}

const O_PATH: c_int = 0o10000000;
extern "c" fn open(path: [*:0]const u8, flags: c_int, ...) c_int;

fn readFile(gpa: std.mem.Allocator, path: []const u8, limit: usize) ![]u8 {
    var buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const z = try std.fmt.bufPrintSentinel(&buf, "{s}", .{path}, 0);
    const fd = open(z.ptr, sys.O_CLOEXEC);
    if (fd < 0) return error.FileNotFound;
    defer sys.closeFd(fd);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    while (true) {
        try out.ensureUnusedCapacity(gpa, 64 * 1024);
        const space = out.unusedCapacitySlice();
        const n = std.c.read(fd, space.ptr, space.len);
        if (n < 0) return error.ReadFailed;
        if (n == 0) break;
        out.items.len += @intCast(n);
        if (out.items.len > limit) return error.FileTooBig;
    }
    return out.toOwnedSlice(gpa);
}

// ---- tests -----------------------------------------------------------------

const testing = std.testing;

/// Collects what `Services` reports, as `Platform` would queue it.
const TestSink = struct {
    arena: std.heap.ArenaAllocator,
    events: std.ArrayList(types.Event) = .empty,

    fn init() TestSink {
        return .{ .arena = .init(testing.allocator) };
    }

    fn deinit(self: *TestSink) void {
        self.events.deinit(testing.allocator);
        self.arena.deinit();
    }

    fn sink(self: *TestSink) Sink {
        return .{ .ctx = self, .push = push, .arena = arenaOf };
    }

    fn push(ctx: *anyopaque, window: types.WindowId, data: types.Event.Data) void {
        const self: *TestSink = @ptrCast(@alignCast(ctx));
        self.events.append(testing.allocator, .{ .window = window, .data = data }) catch @panic("oom");
    }

    fn arenaOf(ctx: *anyopaque) std.mem.Allocator {
        const self: *TestSink = @ptrCast(@alignCast(ctx));
        return self.arena.allocator();
    }

    fn take(self: *TestSink) types.Event {
        std.debug.assert(self.events.items.len > 0);
        return self.events.orderedRemove(0);
    }
};

/// A desktop on the other end of a socket pair: `Services` talks to it as
/// it would to the bus, minus the daemon.
const Harness = struct {
    ends: [2]dbus.Connection,
    bus: ?dbus.Connection,
    sink: TestSink,
    svc: Services,

    fn init(self: *Harness) !void {
        self.ends = try dbus.Connection.pair(testing.allocator, .{});
        self.bus = self.ends[0];
        self.sink = .init();
        self.svc = .init(testing.allocator, &self.bus, self.sink.sink(), "dev.zer0.test", false);
    }

    fn deinit(self: *Harness) void {
        self.svc.deinit();
        if (self.bus) |*b| b.deinit();
        self.ends[1].deinit();
        self.sink.deinit();
    }

    fn peer(self: *Harness) *dbus.Connection {
        return &self.ends[1];
    }

    /// Run what reached our end through `Services`, as `System` does.
    fn pump(self: *Harness) !void {
        const b = &(self.bus orelse return);
        while (try b.dispatch()) |m| _ = self.svc.handle(&m);
    }

    /// The next call the desktop receives that is not a match rule. The
    /// rules skipped on the way are appended to `rules` when given.
    fn nextCall(self: *Harness, rules: ?*std.ArrayList(u8)) !dbus.Message {
        const p = self.peer();
        while (true) {
            if (try p.dispatch()) |m| {
                if (m.kind != .method_call) continue;
                if (std.mem.eql(u8, m.member.?, "AddMatch") or std.mem.eql(u8, m.member.?, "RemoveMatch")) {
                    if (rules) |list| {
                        var r = m.reader();
                        try list.print(testing.allocator, "{s} {s}\n", .{ m.member.?, try r.string() });
                    }
                    continue;
                }
                return m;
            }
            if (!try p.wait(std.time.ns_per_s)) return error.Timeout;
        }
    }

    /// Match rules that reached the desktop so far, without waiting.
    fn drainRules(self: *Harness, rules: *std.ArrayList(u8)) !void {
        while (try self.peer().dispatch()) |m| {
            if (m.kind != .method_call) continue;
            var r = m.reader();
            try rules.print(testing.allocator, "{s} {s}\n", .{ m.member.?, try r.string() });
        }
    }

    /// The start of a `Response` body; the caller adds the results.
    fn respond(self: *Harness, path: []const u8, code: u32) !*dbus.Writer {
        _ = path;
        const w = self.peer().writer();
        try w.put(code);
        return w;
    }
};

fn optionSig(r: *dbus.Reader, want_key: []const u8) !?[]const u8 {
    var dict = try r.array();
    while (dict.more()) {
        var e = try dict.dictEntry();
        const key = try e.string();
        const v = try e.variant();
        if (std.mem.eql(u8, key, want_key)) return v.sig;
    }
    return null;
}

test "file dialog options marshal as the portal reads them" {
    var w: dbus.Writer = .init(testing.allocator);
    defer w.deinit();
    const filters = [_]types.FileFilter{
        .{ .name = "Text", .globs = &.{"*.txt"} },
        .{ .name = "Images", .globs = &.{ "*.png", "*.jpg" }, .mimes = &.{"image/*"} },
    };
    const choices = [_]types.FileChoice{
        .{ .id = "enc", .label = "Encoding", .options = &.{ .{ .id = "utf8", .label = "UTF-8" }, .{ .id = "latin1", .label = "Latin-1" } }, .initial = "utf8" },
        .{ .id = "ro", .label = "Read only", .initial = "false" },
    };
    try writeFileDialogCall(&w, .{
        .kind = .save,
        .title = "Save as",
        .accept_label = "_Save",
        .filters = &filters,
        .current_filter = 1,
        .folder = "/home/me",
        .file_name = "notes.txt",
        .file = "/home/me/notes.txt",
        .choices = &choices,
    }, "zer0_1", "x11:1e00007");
    try testing.expectEqualStrings("ssa{sv}", w.signature());
    var r = try dbus.Reader.init(w.bytes(), w.signature(), false);
    try testing.expectEqualStrings("x11:1e00007", try r.string());
    try testing.expectEqualStrings("Save as", try r.string());
    var dict = try r.array();
    var seen: usize = 0;
    while (dict.more()) {
        var e = try dict.dictEntry();
        const key = try e.string();
        var v = try e.variant();
        seen += 1;
        if (std.mem.eql(u8, key, "filters")) {
            try testing.expectEqualStrings("a(sa(us))", v.sig);
            var list = try v.array();
            _ = try list.structure();
            var images = try list.structure();
            try testing.expectEqualStrings("Images", try images.string());
            var pats = try images.array();
            var p0 = try pats.structure();
            try testing.expectEqual(@as(u32, 0), try p0.uint32());
            try testing.expectEqualStrings("*.png", try p0.string());
            _ = try pats.structure();
            var p2 = try pats.structure();
            try testing.expectEqual(@as(u32, 1), try p2.uint32());
            try testing.expectEqualStrings("image/*", try p2.string());
            try testing.expect(!pats.more());
        } else if (std.mem.eql(u8, key, "current_filter")) {
            try testing.expectEqualStrings("(sa(us))", v.sig);
            var f = try v.structure();
            try testing.expectEqualStrings("Images", try f.string());
        } else if (std.mem.eql(u8, key, "choices")) {
            try testing.expectEqualStrings("a(ssa(ss)s)", v.sig);
            var list = try v.array();
            var c = try list.structure();
            try testing.expectEqualStrings("enc", try c.string());
            try testing.expectEqualStrings("Encoding", try c.string());
            var opts = try c.array();
            _ = try opts.structure();
            var latin = try opts.structure();
            try testing.expectEqualStrings("latin1", try latin.string());
            try testing.expectEqualStrings("utf8", try c.string());
            var box = try list.structure();
            _ = try box.string();
            _ = try box.string();
            var none_opts = try box.array();
            try testing.expect(!none_opts.more());
        } else if (std.mem.eql(u8, key, "current_folder") or std.mem.eql(u8, key, "current_file")) {
            try testing.expectEqualStrings("ay", v.sig);
            const bytes = try v.byteArray();
            try testing.expectEqual(@as(u8, 0), bytes[bytes.len - 1]);
            try testing.expect(std.mem.startsWith(u8, bytes, "/home/me"));
        } else if (std.mem.eql(u8, key, "current_name")) {
            try testing.expectEqualStrings("notes.txt", try v.string());
        } else if (std.mem.eql(u8, key, "multiple") or std.mem.eql(u8, key, "directory")) {
            return error.TestUnexpectedResult; // not for a save dialog
        }
    }
    // handle_token, accept_label, modal, filters, current_filter, choices,
    // current_folder, current_name, current_file
    try testing.expectEqual(@as(usize, 9), seen);
}

test "a folder dialog asks for a directory and skips save options" {
    var w: dbus.Writer = .init(testing.allocator);
    defer w.deinit();
    try writeFileDialogCall(&w, .{ .kind = .folder, .multiple = true, .file_name = "ignored" }, "t", "");
    var r = try dbus.Reader.init(w.bytes(), w.signature(), false);
    _ = try r.string();
    _ = try r.string();
    var probe = r;
    try testing.expectEqualStrings("b", (try optionSig(&probe, "directory")).?);
    probe = r;
    try testing.expectEqualStrings("b", (try optionSig(&probe, "multiple")).?);
    probe = r;
    try testing.expect(try optionSig(&probe, "current_name") == null);
}

test "dialog results decode uris, the chosen filter and choices" {
    var w: dbus.Writer = .init(testing.allocator);
    defer w.deinit();
    try w.put(@as(u32, 0));
    try w.beginArray("{sv}");
    try w.put(dbus.DictEntry([]const u8, dbus.Variant([]const []const u8)){ .key = "uris", .value = .{ .value = &.{ "file:///tmp/a%20b.txt", "file:///tmp/c.txt" } } });
    try w.put(dbus.DictEntry([]const u8, dbus.Variant([]const struct { []const u8, []const u8 })){ .key = "choices", .value = .{ .value = &.{.{ "enc", "latin1" }} } });
    try w.put(dbus.DictEntry([]const u8, dbus.Variant(struct { []const u8, []const struct { u32, []const u8 } })){ .key = "current_filter", .value = .{ .value = .{ "Images", &.{.{ 0, "*.png" }} } } });
    try w.put(dbus.DictEntry([]const u8, dbus.Variant(u32)){ .key = "unknown", .value = .{ .value = 1 } });
    try w.endArray();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var r = try dbus.Reader.init(w.bytes(), w.signature(), false);
    try testing.expectEqual(@as(u32, 0), try r.uint32());
    var out: types.FileDialogResult = .{ .request = 1, .status = .accepted };
    try readDialogResults(arena.allocator(), &r, &.{ "Text", "Images" }, &out);
    try testing.expectEqual(@as(usize, 2), out.paths.len);
    try testing.expectEqualStrings("/tmp/a b.txt", out.paths[0]);
    try testing.expectEqualStrings("file:///tmp/a%20b.txt", out.uris[0]);
    try testing.expectEqual(@as(?usize, 1), out.filter);
    try testing.expectEqualStrings("latin1", out.choices[0].value);
}

test "notifications marshal as Notify and AddNotification" {
    var w: dbus.Writer = .init(testing.allocator);
    defer w.deinit();
    const n: types.Notification = .{
        .title = "Build done",
        .body = "<b>3</b> warnings & 0 errors",
        .icon = "dialog-information",
        .urgency = .critical,
        .buttons = &.{.{ .id = "open", .label = "Open log" }},
        .category = "transfer.complete",
        .timeout_ms = 5000,
    };
    try writeNotify(&w, testing.allocator, "dev.zer0.test", n, true);
    try testing.expectEqualStrings("susssasa{sv}i", w.signature());
    var r = try dbus.Reader.init(w.bytes(), w.signature(), false);
    try testing.expectEqualStrings("dev.zer0.test", try r.string());
    try testing.expectEqual(@as(u32, 0), try r.uint32());
    try testing.expectEqualStrings("dialog-information", try r.string());
    try testing.expectEqualStrings("Build done", try r.string());
    try testing.expectEqualStrings("&lt;b&gt;3&lt;/b&gt; warnings &amp; 0 errors", try r.string());
    var actions = try r.array();
    for ([_][]const u8{ "default", "", "open", "Open log" }) |want| try testing.expectEqualStrings(want, try actions.string());
    try testing.expect(!actions.more());
    var hints = try r.array();
    var e = try hints.dictEntry();
    try testing.expectEqualStrings("urgency", try e.string());
    var v = try e.variant();
    try testing.expectEqual(@as(u8, 2), try v.byte());
    try testing.expectEqual(@as(i32, 5000), try r.int32());

    w.reset();
    try writePortalNotification(&w, "zer0-1-1", n, null);
    try testing.expectEqualStrings("sa{sv}", w.signature());
    r = try dbus.Reader.init(w.bytes(), w.signature(), false);
    _ = try r.string();
    var probe = r;
    try testing.expectEqualStrings("(sv)", (try optionSig(&probe, "icon")).?);
    probe = r;
    try testing.expectEqualStrings("aa{sv}", (try optionSig(&probe, "buttons")).?);
    probe = r;
    try testing.expectEqualStrings("s", (try optionSig(&probe, "priority")).?);
}

test "file uris percent-encode and decode back" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const uri = try fileUri(arena.allocator(), "/tmp/a b#é.txt");
    try testing.expectEqualStrings("file:///tmp/a%20b%23%C3%A9.txt", uri);
    try testing.expectEqualStrings("/tmp/a b#é.txt", (try uri_list.parse(arena.allocator(), uri)).paths[0]);
    var buf: [48]u8 = undefined;
    try testing.expectEqual(@as(?u32, 17), parsePortalNoteId(portalNoteId(&buf, 17)));
    try testing.expect(parsePortalNoteId("zer0-1-x") == null);
}

test "portal request: subscribe first, follow the reply's path, report the response" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    var rules: std.ArrayList(u8) = .empty;
    defer rules.deinit(testing.allocator);
    const filters = [_]types.FileFilter{ .{ .name = "Text", .globs = &.{"*.txt"} }, .{ .name = "Images", .mimes = &.{"image/png"} } };
    h.svc.showFileDialog(7, .{ .parent = @fromBackingInt(3), .title = "Pick", .filters = &filters, .multiple = true }, "x11:2a");
    const call = try h.nextCall(&rules);
    try testing.expectEqualStrings("OpenFile", call.member.?);
    try testing.expectEqualStrings(chooser_iface, call.interface.?);
    // The subscription went out before the call.
    try testing.expect(std.mem.indexOf(u8, rules.items, "AddMatch type='signal',sender='org.freedesktop.portal.Desktop',interface='org.freedesktop.portal.Request',member='Response',path='/org/freedesktop/portal/desktop/request/peer/zer0_7'") != null);
    var r = call.reader();
    try testing.expectEqualStrings("x11:2a", try r.string());
    // An old portal answers with a path of its own.
    const moved = "/org/freedesktop/portal/desktop/request/old/42";
    try h.peer().writer().put(dbus.ObjectPath{ .path = moved });
    try h.peer().reply(&call);
    try h.pump();
    rules.clearRetainingCapacity();
    // Nothing reported yet.
    try testing.expectEqual(@as(usize, 0), h.sink.events.items.len);
    const w = try h.respond(moved, 0);
    try w.beginArray("{sv}");
    try w.put(dbus.DictEntry([]const u8, dbus.Variant([]const []const u8)){ .key = "uris", .value = .{ .value = &.{"file:///srv/x%20y.png"} } });
    try w.put(dbus.DictEntry([]const u8, dbus.Variant(struct { []const u8, []const struct { u32, []const u8 } })){ .key = "current_filter", .value = .{ .value = .{ "Images", &.{.{ 1, "image/png" }} } } });
    try w.endArray();
    _ = try h.peer().send(dbus.signal(moved, request_iface, "Response"));
    try h.pump();
    const e = h.sink.take();
    try testing.expectEqual(@as(u32, 3), @backingInt(e.window));
    const res = e.data.file_dialog;
    try testing.expectEqual(@as(u32, 7), res.request);
    try testing.expectEqual(types.ServiceStatus.accepted, res.status);
    try testing.expectEqualStrings("/srv/x y.png", res.paths[0]);
    try testing.expectEqual(@as(?usize, 1), res.filter);
    try testing.expectEqual(@as(usize, 0), h.svc.requests.items.len);
    // The subscription moved to the new path and is gone again.
    try h.drainRules(&rules);
    try testing.expect(std.mem.indexOf(u8, rules.items, "RemoveMatch type='signal',sender='org.freedesktop.portal.Desktop',interface='org.freedesktop.portal.Request',member='Response',path='/org/freedesktop/portal/desktop/request/old/42'") != null);
}

test "portal request: cancel closes the request and reports at once" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    // Cancelled before the reply: the close waits for the path.
    h.svc.showFileDialog(1, .{}, "");
    const call = try h.nextCall(null);
    try testing.expect(h.svc.cancel(1));
    try testing.expect(!h.svc.cancel(1));
    try testing.expectEqual(types.ServiceStatus.cancelled, h.sink.take().data.file_dialog.status);
    const path = "/org/freedesktop/portal/desktop/request/peer/zer0_1";
    try h.peer().writer().put(dbus.ObjectPath{ .path = path });
    try h.peer().reply(&call);
    try h.pump();
    const close = try h.nextCall(null);
    try testing.expectEqualStrings("Close", close.member.?);
    try testing.expectEqualStrings(path, close.path.?);
    try testing.expectEqual(@as(usize, 0), h.svc.requests.items.len);

    // Cancelled after the reply: closed straight away, a late response is ignored.
    h.svc.openUri(2, .none, "https://ziglang.org/", "");
    const open_call = try h.nextCall(null);
    try testing.expectEqualStrings("OpenURI", open_call.member.?);
    var r = open_call.reader();
    _ = try r.string();
    try testing.expectEqualStrings("https://ziglang.org/", try r.string());
    try h.peer().writer().put(dbus.ObjectPath{ .path = "/org/freedesktop/portal/desktop/request/peer/zer0_2" });
    try h.peer().reply(&open_call);
    try h.pump();
    try testing.expect(h.svc.cancel(2));
    try testing.expectEqual(types.ServiceStatus.cancelled, h.sink.take().data.open_result.status);
    try testing.expectEqualStrings("Close", (try h.nextCall(null)).member.?);
    const w = try h.respond("", 0);
    try w.beginArray("{sv}");
    try w.endArray();
    _ = try h.peer().send(dbus.signal("/org/freedesktop/portal/desktop/request/peer/zer0_2", request_iface, "Response"));
    try h.pump();
    try testing.expectEqual(@as(usize, 0), h.sink.events.items.len);
}

test "an error reply fails the request, a dropped bus fails the rest" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    h.svc.openPath(1, .none, "/tmp", .show_in_folder, "");
    const call = try h.nextCall(null);
    try testing.expectEqualStrings("OpenDirectory", call.member.?);
    // The directory went along as a descriptor.
    try testing.expectEqual(@as(usize, 1), call.fds.len);
    try h.peer().replyError(&call, "org.freedesktop.portal.Error.NotAllowed", "no");
    try h.pump();
    try testing.expectEqual(types.ServiceStatus.failed, h.sink.take().data.open_result.status);

    h.svc.showFileDialog(2, .{}, "");
    h.svc.notify(3, .{ .title = "held" });
    _ = try h.nextCall(null);
    // The desktop hangs up: System drops the bus and tells the services.
    h.ends[1].deinit();
    h.ends[1] = (try dbus.Connection.pair(testing.allocator, .{}))[1];
    try testing.expectError(error.Disconnected, h.pump());
    h.bus.?.deinit();
    h.bus = null;
    h.svc.dropped();
    try testing.expectEqual(types.ServiceStatus.failed, h.sink.take().data.file_dialog.status);
    try testing.expectEqual(types.NotificationEventKind.failed, h.sink.take().data.notification.kind);
    // With no bus, requests fail at once.
    h.svc.showFileDialog(4, .{}, "");
    try testing.expectEqual(types.ServiceStatus.failed, h.sink.take().data.file_dialog.status);
}

test "notifications wait for the capabilities, then report actions with their token" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    h.svc.notify(1, .{ .title = "Hi", .body = "a < b", .buttons = &.{.{ .id = "reply", .label = "Reply" }} });
    h.svc.notify(2, .{ .title = "Second" });
    const caps = try h.nextCall(null);
    try testing.expectEqualStrings("GetCapabilities", caps.member.?);
    try h.peer().writer().put(@as([]const []const u8, &.{ "actions", "body", "body-markup" }));
    try h.peer().reply(&caps);
    try h.pump();
    const first = try h.nextCall(null);
    try testing.expectEqualStrings("Notify", first.member.?);
    var r = first.reader();
    for (0..4) |_| try r.skip();
    try testing.expectEqualStrings("a &lt; b", try r.string());
    try h.peer().writer().put(@as(u32, 40));
    try h.peer().reply(&first);
    const second = try h.nextCall(null);
    try h.peer().writer().put(@as(u32, 41));
    try h.peer().reply(&second);
    try h.pump();
    _ = try h.peer().sendArgs(dbus.signal(notify_path, notify_name, "ActivationToken"), .{ @as(u32, 40), "token-1" });
    _ = try h.peer().sendArgs(dbus.signal(notify_path, notify_name, "ActionInvoked"), .{ @as(u32, 40), "reply" });
    _ = try h.peer().sendArgs(dbus.signal(notify_path, notify_name, "ActionInvoked"), .{ @as(u32, 99), "not ours" });
    _ = try h.peer().sendArgs(dbus.signal(notify_path, notify_name, "NotificationClosed"), .{ @as(u32, 40), @as(u32, 2) });
    try h.pump();
    const act = h.sink.take().data.notification;
    try testing.expectEqual(@as(u32, 1), act.id);
    try testing.expectEqual(types.NotificationEventKind.activated, act.kind);
    try testing.expectEqualStrings("reply", act.action);
    try testing.expectEqualStrings("token-1", act.activation_token.?);
    const closed = h.sink.take().data.notification;
    try testing.expectEqual(types.NotificationCloseReason.dismissed, closed.reason);
    try testing.expectEqual(@as(usize, 0), h.sink.events.items.len);
    // Closing by the app goes to the server, which answers with the signal.
    h.svc.closeNotification(2);
    const close = try h.nextCall(null);
    try testing.expectEqualStrings("CloseNotification", close.member.?);
    var cr = close.reader();
    try testing.expectEqual(@as(u32, 41), try cr.uint32());
}

test "without a notification server the portal takes notifications" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    h.svc.notify(5, .{ .title = "Portal", .body = "<plain>" });
    const caps = try h.nextCall(null);
    try h.peer().replyError(&caps, "org.freedesktop.DBus.Error.ServiceUnknown", "none");
    try h.pump();
    const add = try h.nextCall(null);
    try testing.expectEqualStrings("AddNotification", add.member.?);
    try testing.expectEqualStrings(pnotify_iface, add.interface.?);
    var r = add.reader();
    const sid = try r.string();
    try testing.expectEqual(@as(?u32, 5), parsePortalNoteId(sid));
    try h.peer().reply(&add);
    // Version 2 puts the activation token in the parameter's platform data.
    const w = h.peer().writer();
    try w.args(.{ sid, "default" });
    try w.beginArray("v");
    try w.beginVariant("a{sv}");
    try writeOptions(w, .{ .@"activation-token" = "tok-2" });
    try w.endVariant();
    try w.endArray();
    _ = try h.peer().send(dbus.signal(portal_path, pnotify_iface, "ActionInvoked"));
    try h.pump();
    const act = h.sink.take().data.notification;
    try testing.expectEqual(@as(u32, 5), act.id);
    try testing.expectEqualStrings("default", act.action);
    try testing.expectEqualStrings("tok-2", act.activation_token.?);
    h.svc.closeNotification(5);
    try testing.expectEqualStrings("RemoveNotification", (try h.nextCall(null)).member.?);
    try testing.expectEqual(types.NotificationCloseReason.closed_by_app, h.sink.take().data.notification.reason);
}

test "inhibit goes to the portal and falls back to the screen saver for idle" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const win: types.WindowId = @fromBackingInt(4);
    h.svc.setInhibit(win, .{ .idle = true, .sleep = true }, "playing", "wayland:abc");
    const call = try h.nextCall(null);
    try testing.expectEqualStrings("Inhibit", call.member.?);
    var r = call.reader();
    try testing.expectEqualStrings("wayland:abc", try r.string());
    try testing.expectEqual(@as(u32, 12), try r.uint32());
    try testing.expect(!h.svc.inhibited(win).any());
    const path = "/org/freedesktop/portal/desktop/request/peer/zer0_i1";
    try h.peer().writer().put(dbus.ObjectPath{ .path = path });
    try h.peer().reply(&call);
    try h.pump();
    try testing.expect(h.svc.inhibited(win).eql(.{ .idle = true, .sleep = true }));
    // The same request again changes nothing; an empty one lets go.
    h.svc.setInhibit(win, .{ .idle = true, .sleep = true }, "playing", "");
    h.svc.setInhibit(win, .{}, "", "");
    const close = try h.nextCall(null);
    try testing.expectEqualStrings("Close", close.member.?);
    try testing.expectEqualStrings(path, close.path.?);
    try testing.expect(!h.svc.inhibited(win).any());

    // No portal: idle goes to org.freedesktop.ScreenSaver.
    h.svc.setInhibit(win, .{ .idle = true }, "reading", "");
    const second = try h.nextCall(null);
    try h.peer().replyError(&second, "org.freedesktop.DBus.Error.ServiceUnknown", "none");
    try h.pump();
    const saver = try h.nextCall(null);
    try testing.expectEqualStrings(saver_name, saver.interface.?);
    try testing.expectEqualStrings("Inhibit", saver.member.?);
    try h.peer().writer().put(@as(u32, 9));
    try h.peer().reply(&saver);
    try h.pump();
    try testing.expect(h.svc.inhibited(win).eql(.{ .idle = true }));
    // Released while a new call is open: the cookie is let go once known.
    h.svc.setInhibit(win, .{}, "", "");
    const un = try h.nextCall(null);
    try testing.expectEqualStrings("UnInhibit", un.member.?);
    var ur = un.reader();
    try testing.expectEqual(@as(u32, 9), try ur.uint32());
}

test "an inhibitor released before its answer is let go when it comes" {
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    const win: types.WindowId = @fromBackingInt(1);
    h.svc.setInhibit(win, .{ .logout = true }, "saving", "");
    const call = try h.nextCall(null);
    h.svc.setInhibit(win, .{}, "", "");
    try testing.expectEqual(@as(usize, 1), h.svc.inhibitors.items.len);
    const path = "/org/freedesktop/portal/desktop/request/peer/zer0_i1";
    try h.peer().writer().put(dbus.ObjectPath{ .path = path });
    try h.peer().reply(&call);
    try h.pump();
    try testing.expectEqualStrings("Close", (try h.nextCall(null)).member.?);
    try testing.expectEqual(@as(usize, 0), h.svc.inhibitors.items.len);
}

test "the fake desktop completes every request" {
    var sink: TestSink = .init();
    defer sink.deinit();
    var none: ?dbus.Connection = null;
    var svc: Services = .init(testing.allocator, &none, sink.sink(), "t", true);
    defer svc.deinit();
    svc.showFileDialog(1, .{}, "");
    try testing.expectEqual(types.ServiceStatus.cancelled, sink.take().data.file_dialog.status);
    svc.fake.?.paths = &.{"/tmp/one two"};
    svc.showFileDialog(2, .{ .choices = &.{.{ .id = "c", .label = "C", .initial = "true" }} }, "x11:1");
    const res = sink.take().data.file_dialog;
    try testing.expectEqualStrings("/tmp/one two", res.paths[0]);
    try testing.expectEqualStrings("file:///tmp/one%20two", res.uris[0]);
    try testing.expectEqualStrings("true", res.choices[0].value);
    try testing.expectEqualStrings("x11:1", svc.fake.?.last_parent.get());
    svc.openUri(3, .none, "https://example.org", "");
    try testing.expectEqual(types.ServiceStatus.accepted, sink.take().data.open_result.status);
    svc.notify(4, .{ .title = "t" });
    svc.fakeActivate(4, "default", "tok");
    try testing.expectEqualStrings("tok", sink.take().data.notification.activation_token.?);
    const win: types.WindowId = @fromBackingInt(1);
    svc.setInhibit(win, .{ .sleep = true }, "r", "");
    try testing.expect(svc.inhibited(win).sleep);
    svc.setInhibit(win, .{}, "", "");
    try testing.expect(!svc.inhibited(win).any());
}

test "without a portal, links and paths go to the launcher" {
    const Launcher = struct {
        var last: [64]u8 = undefined;
        var len: usize = 0;
        var works = true;
        fn run(target: [:0]const u8) bool {
            len = target.len;
            @memcpy(last[0..len], target);
            return works;
        }
        fn expect(want: []const u8) !void {
            try testing.expectEqualStrings(want, last[0..len]);
            len = 0;
        }
    };
    var h: Harness = undefined;
    try h.init();
    defer h.deinit();
    h.svc.launch = Launcher.run;

    // Nobody owns the portal's name.
    h.svc.openUri(1, .none, "https://ziglang.org/", "");
    var call = try h.nextCall(null);
    try h.peer().replyError(&call, "org.freedesktop.DBus.Error.ServiceUnknown", "no portal");
    try h.pump();
    try Launcher.expect("https://ziglang.org/");
    try testing.expectEqual(types.ServiceStatus.accepted, h.sink.take().data.open_result.status);

    // A portal that refuses is not worked around.
    h.svc.openUri(2, .none, "https://ziglang.org/", "");
    call = try h.nextCall(null);
    try h.peer().replyError(&call, "org.freedesktop.portal.Error.NotAllowed", "no");
    try h.pump();
    try Launcher.expect("");
    try testing.expectEqual(types.ServiceStatus.failed, h.sink.take().data.open_result.status);

    // Showing an item opens its folder; one cancelled meanwhile opens nothing.
    h.svc.openPath(3, .none, "/usr/bin", .show_in_folder, "");
    call = try h.nextCall(null);
    try h.peer().replyError(&call, "org.freedesktop.DBus.Error.UnknownMethod", "old portal");
    try h.pump();
    try Launcher.expect("/usr");
    _ = h.sink.take();
    h.svc.openUri(4, .none, "https://ziglang.org/", "");
    call = try h.nextCall(null);
    try testing.expect(h.svc.cancel(4));
    _ = h.sink.take();
    try h.peer().replyError(&call, "org.freedesktop.DBus.Error.ServiceUnknown", "no portal");
    try h.pump();
    try Launcher.expect("");

    // No session bus at all, and a launcher that is missing.
    var none: ?dbus.Connection = null;
    const bus = h.svc.bus;
    h.svc.bus = &none;
    defer h.svc.bus = bus;
    h.svc.openUri(5, .none, "mailto:a@example.org", "");
    try Launcher.expect("mailto:a@example.org");
    try testing.expectEqual(types.ServiceStatus.accepted, h.sink.take().data.open_result.status);
    Launcher.works = false;
    h.svc.openUri(6, .none, "https://ziglang.org/", "");
    try testing.expectEqual(types.ServiceStatus.failed, h.sink.take().data.open_result.status);
    Launcher.len = 0;
    // Not a link: never handed on as an option.
    h.svc.openUri(7, .none, "--version", "");
    try Launcher.expect("");
    try testing.expectEqual(types.ServiceStatus.failed, h.sink.take().data.open_result.status);
}
