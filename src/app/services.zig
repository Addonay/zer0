//! Desktop services from an app: file dialogs, opening links and files,
//! notifications and keeping the session awake, through `zer0.Ui`.
//!
//! The calls are queued like every `Ui` call and carried out on the UI
//! thread through a `Bridge` the window host installs (zer0.os in a real
//! window, anything else in a test). Each request remembers the action to
//! send when it finishes; the window host passes the matching `zer0.os`
//! event to `handleEvent`, which fills the action's payload and runs it
//! through `onAction` straight away, so slices in the payload are valid for
//! the whole of `onAction` and no longer.
const std = @import("std");
const os = @import("../os/root.zig");
const payload = @import("../ui/payload.zig");

/// Sent with `Ui.showFileDialog`'s action. `paths` and friends live until
/// `onAction` returns; copy what you keep.
pub const FileDialogResult = os.FileDialogResult;
/// Sent with `Ui.openUri`'s and `Ui.openPath`'s action.
pub const OpenResult = os.OpenResult;

/// What `Ui.notify` hands back, to close the notification or tell its
/// events apart.
pub const NotificationId = enum(u32) { none = 0, _ };

/// Sent with `Ui.notify`'s action for each click, closing or failure.
pub const NotificationResult = struct {
    id: NotificationId,
    kind: os.NotificationEventKind,
    /// The button id, or "default" for the notification itself.
    action: []const u8 = "",
    activation_token: ?[]const u8 = null,
    reason: os.NotificationCloseReason = .unknown,
};

/// How the runtime reaches the desktop. Every function runs on the UI
/// thread. Request ids are those of the `zer0.os` events that answer them.
pub const Bridge = struct {
    ctx: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        showFileDialog: *const fn (ctx: *anyopaque, options: os.FileDialogOptions) u32,
        openUri: *const fn (ctx: *anyopaque, uri: []const u8) u32,
        openPath: *const fn (ctx: *anyopaque, path: []const u8, how: os.OpenHow) u32,
        notify: *const fn (ctx: *anyopaque, n: os.Notification) u32,
        closeNotification: *const fn (ctx: *anyopaque, id: u32) void,
        setInhibit: *const fn (ctx: *anyopaque, flags: os.Inhibit, reason: []const u8) void,
        /// Raise the window with a token from a notification click.
        activateWith: *const fn (ctx: *anyopaque, token: []const u8) void,
    };
};

/// One queued call with its own copies of everything it names.
pub const Call = struct {
    arena: std.heap.ArenaAllocator,
    what: What,
    /// The action to send when it finishes, as bytes like every queued action.
    done: ?[]const u8 = null,

    pub const What = union(enum) {
        file_dialog: os.FileDialogOptions,
        open_uri: []const u8,
        open_path: struct { path: []const u8, how: os.OpenHow },
        notify: struct { id: NotificationId, n: os.Notification, raise: bool },
        close_notification: NotificationId,
        inhibit: struct { flags: os.Inhibit, reason: []const u8 },
    };

    /// Copy `what` and `done` into a call of their own.
    pub fn create(gpa: std.mem.Allocator, what: What, done: ?[]const u8) !*Call {
        const call = try gpa.create(Call);
        errdefer gpa.destroy(call);
        call.* = .{ .arena = .init(gpa), .what = undefined };
        errdefer call.arena.deinit();
        const a = call.arena.allocator();
        call.what = switch (what) {
            .file_dialog => |o| .{ .file_dialog = try copyDialog(a, o) },
            .open_uri => |u| .{ .open_uri = try a.dupe(u8, u) },
            .open_path => |p| .{ .open_path = .{ .path = try a.dupe(u8, p.path), .how = p.how } },
            .notify => |n| .{ .notify = .{ .id = n.id, .n = try copyNotification(a, n.n), .raise = n.raise } },
            .close_notification => what,
            .inhibit => |i| .{ .inhibit = .{ .flags = i.flags, .reason = try a.dupe(u8, i.reason) } },
        };
        if (done) |bytes| call.done = try a.dupe(u8, bytes);
        return call;
    }

    pub fn destroy(self: *Call) void {
        const gpa = self.arena.child_allocator;
        self.arena.deinit();
        gpa.destroy(self);
    }
};

fn dupeList(a: std.mem.Allocator, list: []const []const u8) ![]const []const u8 {
    const out = try a.alloc([]const u8, list.len);
    for (list, out) |s, *d| d.* = try a.dupe(u8, s);
    return out;
}

fn dupeOpt(a: std.mem.Allocator, s: ?[]const u8) !?[]const u8 {
    return if (s) |v| try a.dupe(u8, v) else null;
}

fn copyDialog(a: std.mem.Allocator, o: os.FileDialogOptions) !os.FileDialogOptions {
    var out = o;
    out.title = try a.dupe(u8, o.title);
    out.accept_label = try dupeOpt(a, o.accept_label);
    out.folder = try dupeOpt(a, o.folder);
    out.file_name = try dupeOpt(a, o.file_name);
    out.file = try dupeOpt(a, o.file);
    const filters = try a.alloc(os.FileFilter, o.filters.len);
    for (o.filters, filters) |f, *d| d.* = .{ .name = try a.dupe(u8, f.name), .globs = try dupeList(a, f.globs), .mimes = try dupeList(a, f.mimes) };
    out.filters = filters;
    const choices = try a.alloc(os.FileChoice, o.choices.len);
    for (o.choices, choices) |c, *d| {
        const opts = try a.alloc(os.FileChoiceOption, c.options.len);
        for (c.options, opts) |src, *dst| dst.* = .{ .id = try a.dupe(u8, src.id), .label = try a.dupe(u8, src.label) };
        d.* = .{ .id = try a.dupe(u8, c.id), .label = try a.dupe(u8, c.label), .options = opts, .initial = try a.dupe(u8, c.initial) };
    }
    out.choices = choices;
    return out;
}

fn copyNotification(a: std.mem.Allocator, n: os.Notification) !os.Notification {
    var out = n;
    out.title = try a.dupe(u8, n.title);
    out.body = try a.dupe(u8, n.body);
    out.icon = try dupeOpt(a, n.icon);
    out.category = try dupeOpt(a, n.category);
    const buttons = try a.alloc(os.NotificationButton, n.buttons.len);
    for (n.buttons, buttons) |b, *d| d.* = .{ .id = try a.dupe(u8, b.id), .label = try a.dupe(u8, b.label) };
    out.buttons = buttons;
    return out;
}

const WaitKind = enum { file_dialog, open, notification };

/// A request on its way, and what to send when it answers.
const Wait = struct {
    kind: WaitKind,
    /// The id of the `zer0.os` event that answers it.
    os_id: u32,
    note: NotificationId = .none,
    raise: bool = false,
    done: ?[]u8,
};

/// Lives in the runtime: the bridge, and the requests that wait for an answer.
pub const State = struct {
    bridge: ?Bridge = null,
    waits: std.ArrayList(Wait) = .empty,

    pub fn deinit(self: *State, gpa: std.mem.Allocator) void {
        for (self.waits.items) |w| if (w.done) |b| gpa.free(b);
        self.waits.deinit(gpa);
        self.* = undefined;
    }

    fn find(self: *const State, kind: WaitKind, os_id: u32) ?usize {
        for (self.waits.items, 0..) |w, i| if (w.kind == kind and w.os_id == os_id) return i;
        return null;
    }

    fn findNote(self: *const State, id: NotificationId) ?usize {
        for (self.waits.items, 0..) |w, i| if (w.kind == .notification and w.note == id) return i;
        return null;
    }
};

/// Carry out a queued call. Without a bridge (no window yet, or a test
/// without one) requests answer `failed` at once, as they would on a
/// desktop that has no such service.
pub fn run(rt: anytype, call: *const Call) !void {
    const st = &rt.services;
    const gpa = rt.allocator;
    const b = st.bridge orelse return failAtOnce(rt, call);
    switch (call.what) {
        .file_dialog => |o| try remember(st, gpa, .file_dialog, b.vtable.showFileDialog(b.ctx, o), .none, false, call.done),
        .open_uri => |u| try remember(st, gpa, .open, b.vtable.openUri(b.ctx, u), .none, false, call.done),
        .open_path => |p| try remember(st, gpa, .open, b.vtable.openPath(b.ctx, p.path, p.how), .none, false, call.done),
        .notify => |n| try remember(st, gpa, .notification, b.vtable.notify(b.ctx, n.n), n.id, n.raise, call.done),
        .close_notification => |id| if (st.findNote(id)) |i| b.vtable.closeNotification(b.ctx, st.waits.items[i].os_id),
        .inhibit => |i| b.vtable.setInhibit(b.ctx, i.flags, i.reason),
    }
}

/// Notifications the runtime keeps track of at most; the portal never
/// reports one closed, so without a bound they would pile up.
const max_notifications = 256;

fn remember(st: *State, gpa: std.mem.Allocator, kind: WaitKind, os_id: u32, note: NotificationId, raise: bool, done: ?[]const u8) !void {
    // A notification without an action is still tracked, so it can be
    // closed and can raise the window.
    if (done == null and kind != .notification) return;
    if (kind == .notification) {
        var count: usize = 0;
        var oldest: ?usize = null;
        for (st.waits.items, 0..) |w, i| if (w.kind == .notification) {
            count += 1;
            if (oldest == null) oldest = i;
        };
        if (count >= max_notifications) {
            const w = st.waits.orderedRemove(oldest.?);
            if (w.done) |b| gpa.free(b);
        }
    }
    const copy = if (done) |bytes| try gpa.dupe(u8, bytes) else null;
    errdefer if (copy) |c| gpa.free(c);
    try st.waits.append(gpa, .{ .kind = kind, .os_id = os_id, .note = note, .raise = raise, .done = copy });
}

fn failAtOnce(rt: anytype, call: *const Call) !void {
    const done = call.done orelse return;
    switch (call.what) {
        .file_dialog => try send(rt, done, FileDialogResult{ .request = 0, .status = .failed }),
        .open_uri, .open_path => try send(rt, done, OpenResult{ .request = 0, .status = .failed }),
        .notify => |n| try send(rt, done, NotificationResult{ .id = n.id, .kind = .failed }),
        .close_notification, .inhibit => {},
    }
}

/// Run the action in `done` with `value` as its payload.
fn send(rt: anytype, done: []const u8, value: anytype) !void {
    const Rt = @TypeOf(rt.*);
    const action = Rt.decodeAction(done);
    rt.needs_paint = true;
    if (comptime @hasDecl(@TypeOf(rt.app), "forwardPayload")) {
        try rt.app.forwardPayload(action, value);
    } else {
        try rt.deliverAction(payload.withPayload(Rt.Action, action, value) orelse return);
    }
    _ = try rt.graph.flushBindings();
}

/// Answer a waiting request with its `zer0.os` event. False when the event
/// is not one of this runtime's, so the app's `onOsEvent` gets it.
pub fn handleEvent(rt: anytype, event: os.Event) !bool {
    const st = &rt.services;
    const gpa = rt.allocator;
    switch (event.data) {
        .file_dialog => |r| {
            const i = st.find(.file_dialog, r.request) orelse return false;
            const w = st.waits.orderedRemove(i);
            defer if (w.done) |b| gpa.free(b);
            if (w.done) |b| try send(rt, b, r);
            return true;
        },
        .open_result => |r| {
            const i = st.find(.open, r.request) orelse return false;
            const w = st.waits.orderedRemove(i);
            defer if (w.done) |b| gpa.free(b);
            if (w.done) |b| try send(rt, b, r);
            return true;
        },
        .notification => |n| {
            const i = st.find(.notification, n.id) orelse return false;
            const w = st.waits.items[i];
            const over = n.kind != .activated;
            if (over) _ = st.waits.orderedRemove(i);
            defer if (over) if (w.done) |b| gpa.free(b);
            if (n.kind == .activated and w.raise) if (n.activation_token) |token| if (st.bridge) |b| b.vtable.activateWith(b.ctx, token);
            if (w.done) |b| try send(rt, b, NotificationResult{ .id = w.note, .kind = n.kind, .action = n.action, .activation_token = n.activation_token, .reason = n.reason });
            return true;
        },
        else => return false,
    }
}

/// Open a link's `url` (the `link` widget), reporting to nobody: its
/// `.open_result` reaches the app's `onOsEvent`.
pub fn openLink(rt: anytype, url: []const u8) void {
    const b = rt.services.bridge orelse return;
    _ = b.vtable.openUri(b.ctx, url);
}

/// The `zer0.os` side of a `Bridge`: requests go to the platform, with the
/// window as their parent.
pub const OsBridge = struct {
    plat: *os.Platform,
    window: *os.Window,

    pub fn bridge(self: *OsBridge) Bridge {
        return .{ .ctx = self, .vtable = &vtable };
    }

    const vtable: Bridge.VTable = .{
        .showFileDialog = showFileDialog,
        .openUri = openUri,
        .openPath = openPath,
        .notify = notify,
        .closeNotification = closeNotification,
        .setInhibit = setInhibit,
        .activateWith = activateWith,
    };

    fn of(ctx: *anyopaque) *OsBridge {
        return @ptrCast(@alignCast(ctx));
    }

    fn showFileDialog(ctx: *anyopaque, options: os.FileDialogOptions) u32 {
        const self = of(ctx);
        var o = options;
        if (o.parent == .none) o.parent = self.window.id;
        return self.plat.showFileDialog(o);
    }

    fn openUri(ctx: *anyopaque, uri: []const u8) u32 {
        const self = of(ctx);
        return self.plat.openUri(uri, self.window);
    }

    fn openPath(ctx: *anyopaque, path: []const u8, how: os.OpenHow) u32 {
        const self = of(ctx);
        return self.plat.openPath(path, how, self.window);
    }

    fn notify(ctx: *anyopaque, n: os.Notification) u32 {
        return of(ctx).plat.notify(n);
    }

    fn closeNotification(ctx: *anyopaque, id: u32) void {
        of(ctx).plat.closeNotification(id);
    }

    fn setInhibit(ctx: *anyopaque, flags: os.Inhibit, reason: []const u8) void {
        of(ctx).window.setInhibit(flags, reason);
    }

    fn activateWith(ctx: *anyopaque, token: []const u8) void {
        of(ctx).window.activateWith(token);
    }
};

test "calls copy what they name" {
    var title = "Open".*;
    var glob = "*.txt".*;
    const filters = [_]os.FileFilter{.{ .name = "Text", .globs = &.{&glob} }};
    const call = try Call.create(std.testing.allocator, .{ .file_dialog = .{ .title = &title, .filters = &filters, .folder = "/tmp" } }, "abc");
    defer call.destroy();
    title[0] = 'X';
    glob[0] = '?';
    try std.testing.expectEqualStrings("Open", call.what.file_dialog.title);
    try std.testing.expectEqualStrings("*.txt", call.what.file_dialog.filters[0].globs[0]);
    try std.testing.expectEqualStrings("abc", call.done.?);
    const note = try Call.create(std.testing.allocator, .{ .notify = .{ .id = @fromBackingInt(1), .n = .{ .title = "t", .buttons = &.{.{ .id = "a", .label = "A" }} }, .raise = true } }, null);
    defer note.destroy();
    try std.testing.expectEqualStrings("A", note.what.notify.n.buttons[0].label);
}

const TestBridge = struct {
    dialogs: u32 = 0,
    last_title: [32]u8 = undefined,
    title_len: usize = 0,
    uri: [64]u8 = undefined,
    uri_len: usize = 0,
    closed: u32 = 0,
    inhibit: os.Inhibit = .{},
    token: [32]u8 = undefined,
    token_len: usize = 0,

    fn bridge(self: *TestBridge) Bridge {
        return .{ .ctx = self, .vtable = &.{
            .showFileDialog = showFileDialog,
            .openUri = openUri,
            .openPath = openPath,
            .notify = notify,
            .closeNotification = closeNotification,
            .setInhibit = setInhibit,
            .activateWith = activateWith,
        } };
    }

    fn of(ctx: *anyopaque) *TestBridge {
        return @ptrCast(@alignCast(ctx));
    }

    fn keep(buf: []u8, len: *usize, s: []const u8) void {
        len.* = @min(s.len, buf.len);
        @memcpy(buf[0..len.*], s[0..len.*]);
    }

    fn showFileDialog(ctx: *anyopaque, o: os.FileDialogOptions) u32 {
        const self = of(ctx);
        self.dialogs += 1;
        keep(&self.last_title, &self.title_len, o.title);
        return 41;
    }
    fn openUri(ctx: *anyopaque, uri: []const u8) u32 {
        const self = of(ctx);
        keep(&self.uri, &self.uri_len, uri);
        return 42;
    }
    fn openPath(ctx: *anyopaque, path: []const u8, _: os.OpenHow) u32 {
        return openUri(ctx, path);
    }
    fn notify(_: *anyopaque, _: os.Notification) u32 {
        return 43;
    }
    fn closeNotification(ctx: *anyopaque, id: u32) void {
        of(ctx).closed = id;
    }
    fn setInhibit(ctx: *anyopaque, flags: os.Inhibit, _: []const u8) void {
        of(ctx).inhibit = flags;
    }
    fn activateWith(ctx: *anyopaque, token: []const u8) void {
        const self = of(ctx);
        keep(&self.token, &self.token_len, token);
    }
};

test "Ui service calls reach the bridge and their answers run the app's actions" {
    const runtime_mod = @import("runtime.zig");
    const gpu = @import("gpu");
    const core = @import("../core/root.zig");
    const reactive = @import("../reactive/root.zig");
    const ui = @import("../ui/root.zig");
    const ui_handle = @import("ui_handle.zig");

    const TestApp = struct {
        pub const Action = union(enum) { picked: FileDialogResult, opened: OpenResult, noted: NotificationResult, go };
        picked_path: [32]u8 = undefined,
        picked_len: usize = 0,
        status: ?os.ServiceStatus = null,
        open_status: ?os.ServiceStatus = null,
        note: ?NotificationResult = null,
        note_action: [16]u8 = undefined,
        note_action_len: usize = 0,
        notes: u32 = 0,

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn view(_: *@This(), v: *ui.View(Action)) !void {
            try v.link(.site, "ziglang.org", .{ .url = "https://ziglang.org/" });
        }

        pub fn onAction(self: *@This(), act: Action) !void {
            switch (act) {
                .picked => |r| {
                    self.status = r.status;
                    if (r.paths.len > 0) TestBridge.keep(&self.picked_path, &self.picked_len, r.paths[0]);
                },
                .opened => |r| self.open_status = r.status,
                .noted => |n| {
                    self.notes += 1;
                    self.note = n;
                    TestBridge.keep(&self.note_action, &self.note_action_len, n.action);
                },
                .go => {},
            }
        }
    };
    var dev = try gpu.Device.init(std.testing.allocator, .{ .backend = .dummy, .defaults = .{ .color_format = .rgba8, .depth_format = .depth } });
    defer dev.deinit();
    const rt = try runtime_mod.UiRuntime(TestApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(300, 200));
    defer rt.destroy();
    const h: ui_handle.Ui(TestApp.Action) = rt.handle();
    const t0 = core.time.Instant.fromNs(0);

    // No bridge yet: the request fails at once.
    h.showFileDialog(.{ .title = "early" }, .to(.picked));
    try rt.pump(t0);
    try std.testing.expectEqual(os.ServiceStatus.failed, rt.app.status.?);

    var tb: TestBridge = .{};
    rt.services.bridge = tb.bridge();
    h.showFileDialog(.{ .title = "Pick" }, .to(.picked));
    h.openUri("https://example.org/", .to(.opened));
    h.setInhibit(.{ .idle = true }, "reading");
    const id = h.notify(.{ .title = "Done", .buttons = &.{.{ .id = "show", .label = "Show" }} }, .{ .done = .to(.noted) });
    try rt.pump(t0);
    try std.testing.expectEqualStrings("Pick", tb.last_title[0..tb.title_len]);
    try std.testing.expectEqualStrings("https://example.org/", tb.uri[0..tb.uri_len]);
    try std.testing.expect(tb.inhibit.idle);

    // Answers go to the action that asked; others are left for onOsEvent.
    try std.testing.expect(!try handleEvent(rt, .{ .data = .{ .file_dialog = .{ .request = 99, .status = .accepted } } }));
    try std.testing.expect(try handleEvent(rt, .{ .data = .{ .file_dialog = .{ .request = 41, .status = .accepted, .paths = &.{"/tmp/x.txt"} } } }));
    try std.testing.expectEqualStrings("/tmp/x.txt", rt.app.picked_path[0..rt.app.picked_len]);
    try std.testing.expect(!try handleEvent(rt, .{ .data = .{ .file_dialog = .{ .request = 41, .status = .accepted } } }));
    try std.testing.expect(try handleEvent(rt, .{ .data = .{ .open_result = .{ .request = 42, .status = .accepted } } }));
    try std.testing.expectEqual(os.ServiceStatus.accepted, rt.app.open_status.?);

    // A click raises the window with its token and reaches the app.
    try std.testing.expect(try handleEvent(rt, .{ .data = .{ .notification = .{ .id = 43, .kind = .activated, .action = "show", .activation_token = "tok" } } }));
    try std.testing.expectEqualStrings("tok", tb.token[0..tb.token_len]);
    try std.testing.expectEqual(id, rt.app.note.?.id);
    try std.testing.expectEqualStrings("show", rt.app.note_action[0..rt.app.note_action_len]);
    h.closeNotification(id);
    try rt.pump(t0);
    try std.testing.expectEqual(@as(u32, 43), tb.closed);
    try std.testing.expect(try handleEvent(rt, .{ .data = .{ .notification = .{ .id = 43, .kind = .closed, .reason = .closed_by_app } } }));
    try std.testing.expectEqual(os.NotificationEventKind.closed, rt.app.note.?.kind);
    try std.testing.expect(!try handleEvent(rt, .{ .data = .{ .notification = .{ .id = 43, .kind = .closed } } }));
    try std.testing.expectEqual(@as(usize, 0), rt.services.waits.items.len);

    // A link with a url opens it through the bridge.
    const link = (try rt.resolveMountByKey(.site)).?;
    try std.testing.expectEqualStrings("https://ziglang.org/", rt.host.tree.tipOf(link).?);
    _ = try rt.dispatchAction(link, .activate);
    try std.testing.expectEqualStrings("https://ziglang.org/", tb.uri[0..tb.uri_len]);
}

test "a window host wires the services and onOsEvent" {
    const application = @import("application.zig");
    const reactive = @import("../reactive/root.zig");
    const ui = @import("../ui/root.zig");
    const App = struct {
        pub const Action = union(enum) { picked: FileDialogResult };
        wakes: u32 = 0,
        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }
        pub fn view(_: *@This(), _: *ui.View(Action)) !void {}
        pub fn onAction(_: *@This(), _: Action) !void {}
        pub fn onOsEvent(self: *@This(), event: os.Event) !void {
            if (event.data == .wake) self.wakes += 1;
        }
    };
    // Compiled, not run: opening a window needs a display and a GPU.
    _ = &struct {
        fn open(a: *application.Application) !void {
            _ = try a.open(App, {}, .{});
        }
    }.open;
}
