//! Authoring, state and async through the whole runtime (spec 03, 39, 40,
//! 41): actions as transactions, effects after commit, scope owners with
//! remembered state and mount hooks, resources, cancellable work, a graph
//! shared by two windows, diagnostics, commands, forms, settings and undo.
const std = @import("std");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const testing_mod = @import("../testing.zig");
const app_mod = @import("../app.zig");

const Harness = testing_mod.Harness;

// ---- actions run as one transaction ----

const Transfer = struct {
    pub const Action = union(enum) { move: i64, move_then_fail: i64, nothing };
    from: reactive.Cell(i64),
    to: reactive.Cell(i64),
    total: reactive.Memo(i64),
    seen_from: i64 = 0,

    pub fn init(graph: *reactive.Graph) !Transfer {
        const from = try reactive.Cell(i64).create(graph, 100);
        const to = try reactive.Cell(i64).create(graph, 0);
        return .{ .from = from, .to = to, .total = try reactive.Memo(i64).create(graph, Pair{ .a = from, .b = to }, Pair.sum) };
    }

    const Pair = struct {
        a: reactive.Cell(i64),
        b: reactive.Cell(i64),
        fn sum(r: *reactive.Reads, p: Pair) anyerror!i64 {
            return try r.get(p.a) + try r.get(p.b);
        }
    };

    pub fn view(self: *Transfer, v: *ui.View(Action)) !void {
        var col = try v.column(.root, .{});
        var buf: [32]u8 = undefined;
        try col.label(.total, std.fmt.bufPrint(&buf, "{d}", .{try v.read(self.total)}) catch "", .{});
        try col.button(.move, .{ .label = "Move", .activate = .{ .move = 10 } });
        try col.button(.fail, .{ .label = "Fail", .activate = .{ .move_then_fail = 10 } });
    }

    pub fn onAction(self: *Transfer, act: Action) !void {
        switch (act) {
            .move => |n| {
                try self.from.set(try self.from.get() - n);
                // The action reads its own write before it publishes.
                self.seen_from = try self.from.get();
                try self.to.set(try self.to.get() + n);
            },
            .move_then_fail => |n| {
                try self.from.set(try self.from.get() - n);
                try self.to.set(try self.to.get() + n);
                return error.Refused;
            },
            .nothing => {},
        }
    }
};

test "an action publishes once, and a failing action keeps none of its writes" {
    var h = try Harness(Transfer).init(std.testing.allocator, std.testing.io, .init(200, 120));
    defer h.deinit();
    const builds = h.stats().builder_runs;
    try h.click(.move);
    try h.frame();
    try std.testing.expectEqual(@as(i64, 90), try h.app().from.get());
    try std.testing.expectEqual(@as(i64, 10), try h.app().to.get());
    try std.testing.expectEqual(@as(i64, 90), h.app().seen_from);
    // The sum never changed, so the view did not rebuild.
    try std.testing.expectEqual(builds, h.stats().builder_runs);
    try std.testing.expectEqualStrings("100", try h.textOf(.total));

    try std.testing.expectError(error.Refused, h.click(.fail));
    try h.frame();
    try std.testing.expectEqual(@as(i64, 90), try h.app().from.get());
    try std.testing.expectEqual(@as(i64, 10), try h.app().to.get());
    try std.testing.expectEqual(@as(u64, 1), h.stats().hooks_rolled_back);
}

// ---- effects run after commit ----

const Watcher = struct {
    pub const Action = union(enum) { bump, poison };
    count: reactive.Cell(i64),
    poisoned: reactive.Cell(bool),
    scopes: reactive.ScopeTree,
    root: reactive.Scope = undefined,
    log: *std.ArrayList(i64),
    allocator: std.mem.Allocator,

    pub fn initWith(allocator: std.mem.Allocator, graph: *reactive.Graph, log: *std.ArrayList(i64)) !Watcher {
        return .{
            .count = try .create(graph, 0),
            .poisoned = try .create(graph, false),
            .scopes = reactive.ScopeTree.init(graph),
            .log = log,
            .allocator = allocator,
        };
    }

    pub fn onStart(self: *Watcher, _: anytype) !void {
        self.root = try self.scopes.createRoot();
        _ = try self.root.effect(self, record);
    }

    fn record(r: *reactive.Reads, self: *Watcher) anyerror!?reactive.graph.CleanupFn {
        const n = try r.get(self.count);
        if (try r.get(self.poisoned)) return error.Poisoned;
        try self.log.append(self.allocator, n);
        return null;
    }

    pub fn deinit(self: *Watcher) void {
        self.scopes.deinit();
    }

    pub fn view(self: *Watcher, v: *ui.View(Action)) !void {
        _ = self;
        var col = try v.column(.root, .{});
        try col.button(.bump, .{ .label = "Bump", .activate = .bump });
        try col.button(.poison, .{ .label = "Poison", .activate = .poison });
    }

    pub fn onAction(self: *Watcher, act: Action) !void {
        switch (act) {
            .bump => {
                try self.count.set(try self.count.get() + 1);
                try self.count.set(try self.count.get() + 1);
            },
            .poison => try self.poisoned.set(true),
        }
    }
};

test "effects run after the commit, once per publication, and failures are reported" {
    var log: std.ArrayList(i64) = .empty;
    defer log.deinit(std.testing.allocator);
    var h = try Harness(Watcher).initWith(std.testing.allocator, std.testing.io, .init(200, 120), &log);
    defer h.deinit();
    // The effect's first run.
    try std.testing.expectEqualSlices(i64, &.{0}, log.items);
    try h.click(.bump);
    try h.frame();
    // Two writes, one publication, one run that sees the final value.
    try std.testing.expectEqualSlices(i64, &.{ 0, 2 }, log.items);
    try h.click(.poison);
    try h.frame();
    try std.testing.expectEqual(@as(u64, 1), h.stats().effect_failures);
    try std.testing.expectEqual(@as(?anyerror, error.Poisoned), h.rt.last_effect_error);
}

// ---- scope owners: remembered state and mount hooks ----

const Panels = struct {
    pub const Action = union(enum) { toggle: reactive.Cell(bool), show_b: bool, fail_next };
    show_b: reactive.Cell(bool),
    mounted: std.ArrayList(u8) = .empty,
    unmounted: std.ArrayList(u8) = .empty,
    effect_runs: u32 = 0,
    fail: bool = false,
    allocator: std.mem.Allocator,
    /// Scope contexts must outlive the scope, so they live in the app.
    ctx_a: Ctx = undefined,
    ctx_b: Ctx = undefined,

    pub fn initWith(allocator: std.mem.Allocator, graph: *reactive.Graph, _: void) !Panels {
        return .{ .show_b = try .create(graph, true), .allocator = allocator };
    }

    pub fn deinit(self: *Panels) void {
        self.mounted.deinit(self.allocator);
        self.unmounted.deinit(self.allocator);
    }

    const Ctx = struct { app: *Panels, name: u8 };

    fn panel(c: *const Ctx, v: *ui.View(Action), o: ui.Owner) anyerror!void {
        const open = try o.remember(.open, bool, false);
        try o.onMount(c.*, onMounted);
        try o.onUnmount(c.*, onUnmounted);
        try o.effect(.count, c.app, countRun);
        try v.button(.toggle, .{ .label = "Toggle", .activate = .{ .toggle = open } });
        if (try v.read(open)) try v.label(.body, "open", .{});
        if (c.app.fail) return error.BuildFailed;
    }

    fn onMounted(c: Ctx) anyerror!void {
        try c.app.mounted.append(c.app.allocator, c.name);
    }
    fn onUnmounted(c: Ctx) void {
        c.app.unmounted.append(c.app.allocator, c.name) catch {};
    }
    fn countRun(app: *Panels, _: *reactive.Reads) anyerror!void {
        app.effect_runs += 1;
    }

    pub fn view(self: *Panels, v: *ui.View(Action)) !void {
        self.ctx_a = .{ .app = self, .name = 'a' };
        self.ctx_b = .{ .app = self, .name = 'b' };
        var col = try v.column(.root, .{});
        try col.component(.a, .{}, &self.ctx_a, panel);
        if (try v.read(self.show_b)) try col.component(.b, .{}, &self.ctx_b, panel);
        try col.button(.hide, .{ .label = "Hide", .activate = .{ .show_b = false } });
        try col.button(.show, .{ .label = "Show", .activate = .{ .show_b = true } });
    }

    pub fn onAction(self: *Panels, act: Action) !void {
        switch (act) {
            .toggle => |c| try c.set(!try c.get()),
            .show_b => |b| try self.show_b.set(b),
            .fail_next => self.fail = true,
        }
    }
};

test "a scope owner keeps its state across rebuilds and drops it with its mount" {
    var h = try Harness(Panels).initWith(std.testing.allocator, std.testing.io, .init(300, 300), {});
    defer h.deinit();
    try std.testing.expectEqualStrings("ab", h.app().mounted.items);
    try std.testing.expectEqual(@as(u32, 2), h.app().effect_runs);
    try h.expectHidden(.{ .a, .body });

    // Local state opens one panel only, and rebuilds the panel alone.
    const root_builds = h.stats().builder_runs;
    try h.click(.{ .a, .toggle });
    try h.frame();
    try h.expectShown(.{ .a, .body });
    try h.expectHidden(.{ .b, .body });
    try std.testing.expectEqual(root_builds, h.stats().builder_runs);
    // A root rebuild keeps it.
    try h.click(.{ .b, .toggle });
    try h.click(.hide);
    try h.frame();
    try h.expectShown(.{ .a, .body });
    try std.testing.expectEqualStrings("b", h.app().unmounted.items);
    try std.testing.expectEqualStrings("ab", h.app().mounted.items);

    // Back again, b starts from scratch: closed, mounted a second time.
    try h.click(.show);
    try h.frame();
    try h.expectHidden(.{ .b, .body });
    try std.testing.expectEqualStrings("abb", h.app().mounted.items);
    try std.testing.expectEqual(@as(u32, 3), h.app().effect_runs);
    try std.testing.expectEqual(@as(usize, 2), h.rt.owners.count());
}

test "a failed build starts no hooks and keeps no new owner" {
    var h = try Harness(Panels).initWith(std.testing.allocator, std.testing.io, .init(300, 300), {});
    defer h.deinit();
    try h.click(.hide);
    try h.frame();
    const owners = h.rt.owners.count();
    h.app().fail = true;
    h.rt.needs_rebuild = true;
    try std.testing.expectError(error.BuildFailed, h.frame());
    try std.testing.expectEqual(owners, h.rt.owners.count());
    try std.testing.expectEqualStrings("ab", h.app().mounted.items);
    h.app().fail = false;
    try h.frame();
    try h.expectShown(.{ .a, .toggle });
}

// ---- cancellable background work ----

/// Work that spins until it is cancelled, or for a long time.
fn slowWork(task: reactive.Task, n: u32) u32 {
    var spins: u64 = 0;
    while (spins < 4_000_000_000) : (spins += 1) {
        task.checkpoint() catch return 0;
        std.atomic.spinLoopHint();
    }
    return n;
}

fn quickWork(n: u32) u32 {
    return n * 2;
}

const Searcher = struct {
    pub const Action = union(enum) { got: u32, hide };
    got: std.ArrayList(u32) = .empty,
    shown: reactive.Cell(bool),
    ui: app_mod.Ui(Action) = undefined,
    allocator: std.mem.Allocator,

    pub fn initWith(allocator: std.mem.Allocator, graph: *reactive.Graph, _: void) !Searcher {
        return .{ .shown = try .create(graph, true), .allocator = allocator };
    }
    pub fn deinit(self: *Searcher) void {
        self.got.deinit(self.allocator);
    }
    pub fn onStart(self: *Searcher, handle: app_mod.Ui(Action)) !void {
        self.ui = handle;
    }
    fn panel(app: *Searcher, v: *ui.View(Action), o: ui.Owner) anyerror!void {
        try o.onMount(OwnedStart{ .app = app, .token = o.token() }, OwnedStart.start);
        try v.label(.body, "panel", .{});
    }
    const OwnedStart = struct {
        app: *Searcher,
        token: u64,
        fn start(s: OwnedStart) anyerror!void {
            _ = try s.app.ui.spawn(slowWork, .{5}, .to(.got), .{ .owner = s.token });
        }
    };
    pub fn view(self: *Searcher, v: *ui.View(Action)) !void {
        var col = try v.column(.root, .{});
        if (try v.read(self.shown)) try col.component(.panel, .{}, self, panel);
        try col.button(.hide, .{ .label = "Hide", .activate = .hide });
    }
    pub fn onAction(self: *Searcher, act: Action) !void {
        switch (act) {
            .got => |r| try self.got.append(self.allocator, r),
            .hide => try self.shown.set(false),
        }
    }
};

test "latest wins, a cancelled task's result is dropped, and unmounting cancels owned work" {
    var h = try Harness(Searcher).initWith(std.testing.allocator, std.testing.io, .init(200, 200), {});
    defer h.deinit();
    const ui_h = h.handle();
    const tasks = &h.rt.handle_core.tasks;

    // Latest wins among tasks with the same key.
    const old = try ui_h.spawn(slowWork, .{1}, .to(.got), .{ .key = .name("search") });
    const new = try ui_h.spawn(quickWork, .{21}, .to(.got), .{ .key = .name("search") });
    try std.testing.expect(!old.isRunning());
    // A task cancelled by hand.
    const manual = try ui_h.spawn(slowWork, .{7}, .to(.got), .{});
    manual.cancel();
    // The panel's own work goes when the panel does.
    try h.click(.hide);
    try h.frame();
    try tasks.group.await(std.testing.io);
    try h.frame();
    try std.testing.expectEqualSlices(u32, &.{42}, h.app().got.items);
    try std.testing.expect(!new.isRunning());
    try std.testing.expectEqual(@as(u64, 3), tasks.dropped);
    try std.testing.expectEqual(@as(usize, 0), tasks.liveCount());
}

test "work still running when the window closes is cancelled and its result dropped" {
    var h = try Harness(Searcher).initWith(std.testing.allocator, std.testing.io, .init(200, 200), {});
    _ = try h.handle().spawn(slowWork, .{9}, .to(.got), .{});
    // Closing waits for the work, drops its result and frees it.
    h.deinit();
}

// ---- declarative resources ----

/// Held shut so a test can look at the state while an attempt runs.
var search_gate: std.atomic.Value(bool) = .init(true);

fn searchWork(task: reactive.Task, q: []const u8) !u32 {
    while (!search_gate.load(.acquire)) {
        try task.checkpoint();
        std.atomic.spinLoopHint();
    }
    if (std.mem.eql(u8, q, "x")) return error.NotFound;
    return @intCast(q.len * 10);
}

fn holdWork(task: reactive.Task, q: []const u8) !u32 {
    var spins: u64 = 0;
    while (spins < 4_000_000_000) : (spins += 1) {
        try task.checkpoint();
        std.atomic.spinLoopHint();
    }
    return @intCast(q.len);
}

const Finder = struct {
    pub const Action = union(enum) { hide };
    query: std.ArrayList(u8) = .empty,
    query_rev: reactive.Cell(u32),
    shown: reactive.Cell(bool),
    hold: bool = false,
    allocator: std.mem.Allocator,
    last: []const u8 = "",
    text_buf: [64]u8 = undefined,

    pub fn initWith(allocator: std.mem.Allocator, graph: *reactive.Graph, _: void) !Finder {
        return .{ .query_rev = try .create(graph, 0), .shown = try .create(graph, true), .allocator = allocator };
    }
    pub fn deinit(self: *Finder) void {
        self.query.deinit(self.allocator);
    }
    fn setQuery(self: *Finder, q: []const u8) !void {
        self.query.clearRetainingCapacity();
        try self.query.appendSlice(self.allocator, q);
        try self.query_rev.set(try self.query_rev.get() + 1);
    }

    fn panel(app: *Finder, v: *ui.View(Action), _: ui.Owner) anyerror!void {
        _ = try v.read(app.query_rev);
        const load = if (app.hold)
            try v.resource(.held, holdWork, .{ .input = app.query.items })
        else
            try v.resource(.hits, searchWork, .{ .input = app.query.items, .debounce_ms = 90 });
        app.last = switch (load) {
            .idle => "idle",
            .pending => "pending",
            .ready => |n| std.fmt.bufPrint(&app.text_buf, "ready {d}", .{n}) catch "",
            .refreshing => |r| std.fmt.bufPrint(&app.text_buf, "refreshing {d}", .{r.old}) catch "",
            .failed => |f| std.fmt.bufPrint(&app.text_buf, "failed {s} {?d}", .{ f.reason.summary, f.previous }) catch "",
        };
        try v.label(.state, app.last, .{});
    }
    pub fn view(self: *Finder, v: *ui.View(Action)) !void {
        var col = try v.column(.root, .{});
        if (try v.read(self.shown)) try col.component(.finder, .{}, self, panel);
        try col.button(.hide, .{ .label = "Hide", .activate = .hide });
    }
    pub fn onAction(self: *Finder, act: Action) !void {
        switch (act) {
            .hide => try self.shown.set(false),
        }
    }
};

fn settle(h: anytype) !void {
    search_gate.store(true, .release);
    try h.rt.handle_core.tasks.group.await(std.testing.io);
    try h.frame();
    try h.frame();
}

test "a resource waits out its debounce, loads, keeps the old value while refreshing, and reports failure" {
    var h = try Harness(Finder).initWith(std.testing.allocator, std.testing.io, .init(300, 200), {});
    defer h.deinit();
    try h.app().setQuery("abcd");
    try h.frame();
    try std.testing.expectEqualStrings("idle", try h.textOf(.{ .finder, .state }));
    try h.advance(48);
    try std.testing.expectEqualStrings("idle", try h.textOf(.{ .finder, .state }));
    // Typing again restarts the wait.
    try h.app().setQuery("abcde");
    try h.advance(64);
    try std.testing.expectEqualStrings("idle", try h.textOf(.{ .finder, .state }));
    try h.advance(48);
    try settle(&h);
    try std.testing.expectEqualStrings("ready 50", try h.textOf(.{ .finder, .state }));

    search_gate.store(false, .release);
    try h.app().setQuery("ab");
    try h.frame();
    try h.advance(96);
    try std.testing.expectEqualStrings("refreshing 50", try h.textOf(.{ .finder, .state }));
    try settle(&h);
    try std.testing.expectEqualStrings("ready 20", try h.textOf(.{ .finder, .state }));

    try h.app().setQuery("x");
    try h.frame();
    try h.advance(96);
    try settle(&h);
    try std.testing.expectEqualStrings("failed NotFound 20", try h.textOf(.{ .finder, .state }));
}

test "a resource's attempt is cancelled and its result dropped when its owner unmounts" {
    var h = try Harness(Finder).initWith(std.testing.allocator, std.testing.io, .init(300, 200), {});
    defer h.deinit();
    h.app().hold = true;
    try h.app().setQuery("abc");
    try h.frame();
    try h.frame();
    try std.testing.expectEqualStrings("pending", try h.textOf(.{ .finder, .state }));
    try h.click(.hide);
    try settle(&h);
    try std.testing.expectEqual(@as(u64, 1), h.rt.handle_core.tasks.dropped);
    try std.testing.expectEqual(@as(usize, 0), h.rt.owners.resources.count());
}

// ---- one graph for several windows ----

const DocView = struct {
    pub const Action = union(enum) { edit };
    doc: reactive.Cell(i64),
    own: reactive.Cell(i64),
    buf: [16]u8 = undefined,

    pub fn initWith(_: std.mem.Allocator, graph: *reactive.Graph, doc: reactive.Cell(i64)) !DocView {
        return .{ .doc = doc, .own = try .create(graph, 0) };
    }
    pub fn view(self: *DocView, v: *ui.View(Action)) !void {
        var col = try v.column(.root, .{});
        try col.label(.value, std.fmt.bufPrint(&self.buf, "{d}", .{try v.read(self.doc)}) catch "", .{});
        try col.button(.edit, .{ .label = "Edit", .activate = .edit });
    }
    pub fn onAction(self: *DocView, act: Action) !void {
        switch (act) {
            .edit => try self.doc.set(try self.doc.get() + 1),
        }
    }
};

test "one cell feeds two windows on a shared graph, and closing one frees only its own nodes" {
    const gpu = @import("gpu");
    const core = @import("../core/root.zig");
    const Rt = app_mod.UiRuntime(DocView);
    const a = std.testing.allocator;
    var dev = try gpu.Device.init(a, .{ .backend = .dummy, .defaults = .{ .color_format = .rgba8, .depth_format = .depth } });
    defer dev.deinit();
    var graph = reactive.Graph.init(a);
    defer graph.deinit();
    const doc = try reactive.Cell(i64).create(&graph, 7);

    const size = core.geometry.Size.init(200, 120);
    const win_a = try Rt.createInGraph(a, std.testing.io, &dev, 1, size, doc, &graph);
    const win_b = try Rt.createInGraph(a, std.testing.io, &dev, 2, size, doc, &graph);
    defer win_b.destroy();
    const sig: @import("../renderer/root.zig").gpu_renderer.TargetSignature = .{ .color_format = .rgba8, .depth_format = .depth, .sample_count = 1 };
    const Frame = struct {
        fn of(rt: *Rt, s: @TypeOf(sig)) !void {
            _ = try rt.prepareFrame(.fromNs(0), 0, 1.0, s, 200, 120, .black_opaque);
            rt.promoteCandidate();
        }
    };
    try Frame.of(win_a, sig);
    try Frame.of(win_b, sig);

    // An action in window A, seen in window B.
    const edit = (try win_a.resolveMountByKey(.edit)).?;
    _ = try win_a.dispatchAction(edit, .activate);
    try Frame.of(win_a, sig);
    try Frame.of(win_b, sig);
    const label_b = (try win_b.resolveMountByKey(.value)).?;
    try std.testing.expectEqualStrings("8", win_b.host.tree.labelOf(label_b).?);

    const own_a = win_a.app.own;
    const nodes_before = graph.live_nodes;
    win_a.destroy();
    try std.testing.expect(!graph.isAlive(own_a.nodeId()));
    try std.testing.expect(graph.isAlive(doc.nodeId()));
    try std.testing.expect(graph.live_nodes < nodes_before);
    try std.testing.expectEqual(@as(i64, 8), try doc.get());
}

// ---- diagnostics ----

const Broken = struct {
    pub const Action = union(enum) { dup, write };
    dup: reactive.Cell(bool),
    write_in_view: bool = false,
    count: reactive.Cell(i64),

    pub fn init(graph: *reactive.Graph) !Broken {
        return .{ .dup = try .create(graph, false), .count = try .create(graph, 0) };
    }
    pub fn view(self: *Broken, v: *ui.View(Action)) !void {
        var col = try v.column(.list, .{});
        try col.label(.row, "one", .{});
        if (try v.read(self.dup)) try col.label(.row, "two", .{});
        if (self.write_in_view) try self.count.set(1);
        try col.button(.go, .{ .label = "Go", .activate = .dup });
    }
    pub fn onAction(self: *Broken, act: Action) !void {
        switch (act) {
            .dup => try self.dup.set(true),
            .write => {},
        }
    }
};

test "a failed build is reported with the parent path, the cause and a remedy" {
    var h = try Harness(Broken).init(std.testing.allocator, std.testing.io, .init(200, 200));
    defer h.deinit();
    try std.testing.expectEqualStrings("", h.rt.lastDiagnostic());
    try std.testing.expectError(error.DuplicateKey, h.click(.go));
    const report = h.rt.lastDiagnostic();
    try std.testing.expect(std.mem.indexOf(u8, report, "two siblings have the same key") != null);
    try std.testing.expect(std.mem.indexOf(u8, report, ".list") != null);
    try std.testing.expect(std.mem.indexOf(u8, report, "Key.item") != null);
    // The previous tree is still shown.
    try h.expectShown(.go);

    try h.app().dup.set(false);
    h.app().write_in_view = true;
    try std.testing.expectError(error.WriteDuringBuild, h.frame());
    try std.testing.expect(std.mem.indexOf(u8, h.rt.lastDiagnostic(), "send an action") != null);
    h.app().write_in_view = false;
    h.rt.needs_rebuild = true;
    try h.frame();
    try std.testing.expectEqualStrings("", h.rt.lastDiagnostic());
}

test "zer0.debug.rebuilds says which scope rebuilt and why" {
    const debug = @import("../app/debug.zig");
    var h = try Harness(Panels).initWith(std.testing.allocator, std.testing.io, .init(300, 300), {});
    defer h.deinit();
    debug.rebuilds = true;
    defer debug.rebuilds = false;
    try h.click(.{ .a, .toggle });
    try h.frame();
    const why = h.rt.lastRebuildReason();
    try std.testing.expect(std.mem.indexOf(u8, why, "rebuild ") != null);
    try std.testing.expect(std.mem.indexOf(u8, why, ".a") != null);
    try std.testing.expect(std.mem.indexOf(u8, why, "cell") != null);
    try h.click(.hide);
    try h.frame();
    try std.testing.expect(std.mem.startsWith(u8, h.rt.lastRebuildReason(), "rebuild root: cell"));
}

// ---- commands, shortcuts and the palette ----

const Editor = struct {
    pub const Action = union(enum) { save, undo, open_file, typed: []const u8 };
    dirty: reactive.Cell(bool),
    saves: u32 = 0,
    undos: u32 = 0,
    opens: u32 = 0,

    pub fn init(graph: *reactive.Graph) !Editor {
        return .{ .dirty = try .create(graph, false) };
    }
    pub fn view(self: *Editor, v: *ui.View(Action)) !void {
        var col = try v.column(.root, .{ .gap = 8, .padding = .all(8) });
        try col.command(.save, .{ .name = "Save", .shortcut = "Ctrl+S", .enabled = try v.read(self.dirty), .action = .save });
        try col.command(.undo, .{ .name = "Undo", .shortcut = "Ctrl+Z", .action = .undo });
        try col.command(.open_file, .{ .name = "Open File", .shortcut = "Ctrl+K Ctrl+O", .action = .open_file });
        try col.button(.file, .{ .label = "File" });
        if (try col.popover(.file_menu, .{})) |menu| {
            var m = menu;
            try m.commandItem(.save_item, .save);
            try m.commandItem(.undo_item, .undo);
        }
        try col.textField(.body, .{ .change = .to(.typed) });
        try col.commandPalette(.palette, .{});
    }
    pub fn onAction(self: *Editor, act: Action) !void {
        switch (act) {
            .save => {
                self.saves += 1;
                try self.dirty.set(false);
            },
            .undo => self.undos += 1,
            .open_file => self.opens += 1,
            .typed => try self.dirty.set(true),
        }
    }
};

test "a command runs from its shortcut only while enabled, and sequences wait for their second key" {
    var h = try Harness(Editor).init(std.testing.allocator, std.testing.io, .init(400, 300));
    defer h.deinit();
    try h.key(.key_s, .{ .ctrl = true });
    try std.testing.expectEqual(@as(u32, 0), h.app().saves);
    try h.click(.body);
    try h.typeText("hi");
    // Ctrl+S works from inside the text field and does not type.
    try h.key(.key_s, .{ .ctrl = true });
    try h.frame();
    try std.testing.expectEqual(@as(u32, 1), h.app().saves);
    try std.testing.expectEqualStrings("hi", (try h.rt.fieldTextOf(.body)).?);
    // A plain key in a text field is not a shortcut, even one bound alone.
    try h.key(.key_s, .{});
    try std.testing.expectEqual(@as(u32, 1), h.app().saves);
    try h.key(.key_k, .{ .ctrl = true });
    try std.testing.expectEqual(@as(u32, 0), h.app().opens);
    try h.key(.key_o, .{ .ctrl = true });
    try std.testing.expectEqual(@as(u32, 1), h.app().opens);
}

test "menus show a command's shortcut and state, and the palette finds and runs commands" {
    var h = try Harness(Editor).init(std.testing.allocator, std.testing.io, .init(400, 300));
    defer h.deinit();
    try h.click(.file);
    try std.testing.expectEqualStrings("Ctrl+S", try h.textOf(.{ .save_item, .detail }));
    try std.testing.expect((try h.accessOf(.save_item)).states.disabled);
    try h.click(.undo_item);
    try std.testing.expectEqual(@as(u32, 1), h.app().undos);

    try h.key(.key_p, .{ .ctrl = true, .shift = true });
    try h.expectShown(.{ .palette, .query });
    try h.expectFocused(.{ .palette, .query });
    try h.typeText("open");
    try h.frame();
    try h.expectShown(.{ .palette, .items });
    try std.testing.expectEqualStrings("Open File", try h.textOf(.{ .palette, .items, .name }));
    try h.key(.enter, .{});
    try h.frame();
    try std.testing.expectEqual(@as(u32, 1), h.app().opens);
    try h.expectHidden(.{ .palette, .query });
}

// ---- forms ----

const Signup = struct {
    pub const Action = union(enum) { name: []const u8, email: []const u8, send };
    const Values = struct { name: []const u8, email: []const u8 };
    form: reactive.Form(Values),
    sent: u32 = 0,

    pub fn initWith(allocator: std.mem.Allocator, graph: *reactive.Graph, _: void) !Signup {
        var form = try reactive.Form(Values).init(allocator, graph, .{ .name = "", .email = "" });
        errdefer form.deinit();
        try form.rule(.name, required);
        try form.rule(.email, required);
        try form.rule(.email, needsAt);
        return .{ .form = form };
    }
    pub fn deinit(self: *Signup) void {
        self.form.deinit();
    }
    fn required(v: []const u8) reactive.form.ValidationResult {
        return if (v.len == 0) .{ .invalid = "Required" } else .valid;
    }
    fn needsAt(v: []const u8) reactive.form.ValidationResult {
        return if (std.mem.indexOfScalar(u8, v, '@') == null) .{ .invalid = "Needs an @" } else .valid;
    }
    pub fn view(self: *Signup, v: *ui.View(Action)) !void {
        var col = try v.column(.root, .{ .gap = 8, .padding = .all(8) });
        var name = try self.form.formField(&col, .name_field, .name, ui.widgets.FormFieldOptions{ .label = "Name", .required = true });
        try name.textField(.input, .{ .change = .to(.name) });
        var email = try self.form.formField(&col, .email_field, .email, ui.widgets.FormFieldOptions{ .label = "Email" });
        try email.textField(.input, .{ .change = .to(.email) });
        try col.button(.send, .{ .label = "Send", .activate = .send });
    }
    pub fn onAction(self: *Signup, act: Action) !void {
        switch (act) {
            .name => |t| try self.form.set(.name, t),
            .email => |t| try self.form.set(.email, t),
            .send => if (try self.form.submit()) {
                self.sent += 1;
                try self.form.finishSubmit(null);
            },
        }
    }
};

test "a form shows each field's problem once touched and submits only when valid" {
    var h = try Harness(Signup).initWith(std.testing.allocator, std.testing.io, .init(400, 300), {});
    defer h.deinit();
    try h.expectHidden(.{ .email_field, .problem });
    try h.click(.{ .email_field, .input });
    try h.typeText("ada");
    try h.frame();
    try std.testing.expectEqualStrings("Needs an @", try h.textOf(.{ .email_field, .problem }));
    // The untouched name shows nothing until a submit is tried.
    try h.expectHidden(.{ .name_field, .problem });
    try h.click(.send);
    try h.frame();
    try std.testing.expectEqual(@as(u32, 0), h.app().sent);
    try std.testing.expectEqualStrings("Required", try h.textOf(.{ .name_field, .problem }));

    try h.click(.{ .name_field, .input });
    try h.typeText("Ada");
    try h.click(.{ .email_field, .input });
    try h.typeText("@x.dev");
    try h.frame();
    try h.expectHidden(.{ .email_field, .problem });
    try h.click(.send);
    try h.frame();
    try std.testing.expectEqual(@as(u32, 1), h.app().sent);
    try std.testing.expectEqualStrings("ada@x.dev", try h.app().form.get(.email));
}

// ---- settings ----

const Prefs = struct { theme: []const u8 = "dark", size: f32 = 14 };
/// Its own directory: several test runs may be going at once.
const Place = struct { io: std.Io, dir: []const u8 };

const Preferences = struct {
    pub const Action = union(enum) { bigger, light };
    prefs: app_mod.settings.Settings(Prefs),
    buf: [32]u8 = undefined,

    pub fn initWith(allocator: std.mem.Allocator, graph: *reactive.Graph, at: Place) !Preferences {
        return .{ .prefs = try .load(allocator, at.io, graph, "zer0-test", .{}, .{ .dir = at.dir, .save_after_ms = 20 }) };
    }
    pub fn onStart(self: *Preferences, handle: app_mod.Ui(Action)) !void {
        self.prefs.autosave(handle);
    }
    pub fn deinit(self: *Preferences) void {
        self.prefs.deinit();
    }
    pub fn view(self: *Preferences, v: *ui.View(Action)) !void {
        const p = try self.prefs.read(v);
        var col = try v.column(.root, .{});
        try col.label(.size, std.fmt.bufPrint(&self.buf, "{s} {d}", .{ p.theme, p.size }) catch "", .{});
        try col.button(.bigger, .{ .label = "Bigger", .activate = .bigger });
        try col.button(.light, .{ .label = "Light", .activate = .light });
    }
    pub fn onAction(self: *Preferences, act: Action) !void {
        var p = self.prefs.get();
        switch (act) {
            .bigger => p.size += 1,
            .light => p.theme = "light",
        }
        try self.prefs.set(p);
    }
};

test "settings show in the view, save after a pause in the background, and load next time" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var dir_buf: [64]u8 = undefined;
    const at: Place = .{ .io = io, .dir = try std.fmt.bufPrint(&dir_buf, ".zig-cache/tmp/{s}", .{tmp.sub_path}) };
    {
        var h = try Harness(Preferences).initWith(std.testing.allocator, io, .init(300, 200), at);
        defer h.deinit();
        try std.testing.expectEqualStrings("dark 14", try h.textOf(.size));
        try h.click(.bigger);
        try h.click(.bigger);
        try h.click(.light);
        try h.frame();
        try std.testing.expectEqualStrings("light 16", try h.textOf(.size));
        try h.rt.handle_core.tasks.group.await(io);
        try h.frame();
        try std.testing.expect(!h.app().prefs.isDirty());
        const text = try tmp.dir.readFileAlloc(io, "settings.json", std.testing.allocator, .limited(4096));
        defer std.testing.allocator.free(text);
        try std.testing.expect(std.mem.indexOf(u8, text, "\"light\"") != null);
        // The temporary file was renamed away.
        try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, "settings.json.tmp", .{}));
        // A change still waiting when the window closes is written on the way out.
        try h.click(.bigger);
    }
    var h = try Harness(Preferences).initWith(std.testing.allocator, io, .init(300, 200), at);
    defer h.deinit();
    try std.testing.expectEqualStrings("light 17", try h.textOf(.size));
}

// ---- undo history ----

const Counter = struct {
    pub const Action = union(enum) { add, undo, redo };
    history: reactive.History(i64),
    buf: [16]u8 = undefined,

    pub fn init(graph: *reactive.Graph) !Counter {
        return .{ .history = try .init(graph, 0, .{}) };
    }
    pub fn deinit(self: *Counter) void {
        self.history.deinit();
    }
    pub fn view(self: *Counter, v: *ui.View(Action)) !void {
        try self.history.commands(v, Action.undo, Action.redo);
        var col = try v.column(.root, .{});
        try col.label(.value, std.fmt.bufPrint(&self.buf, "{d}", .{try v.read(self.history.valueCell())}) catch "", .{});
        try col.button(.add, .{ .label = "Add", .activate = .add });
        try col.button(.edit, .{ .label = "Edit" });
        if (try col.popover(.edit_menu, .{})) |menu| {
            var m = menu;
            try m.commandItem(.undo_item, .undo);
            try m.commandItem(.redo_item, .redo);
        }
    }
    pub fn onAction(self: *Counter, act: Action) !void {
        switch (act) {
            .add => _ = try self.history.push(self.history.current() + 1, "Add", .fromNs(0), null),
            .undo => _ = try self.history.undo(),
            .redo => _ = try self.history.redo(),
        }
    }
};

test "undo and redo through Ctrl+Z and Ctrl+Shift+Z, and menu items that follow the history" {
    var h = try Harness(Counter).init(std.testing.allocator, std.testing.io, .init(300, 200));
    defer h.deinit();
    try h.click(.add);
    try h.click(.add);
    try std.testing.expectEqualStrings("2", try h.textOf(.value));
    try h.key(.key_z, .{ .ctrl = true });
    try std.testing.expectEqualStrings("1", try h.textOf(.value));
    try h.key(.key_z, .{ .ctrl = true, .shift = true });
    try std.testing.expectEqualStrings("2", try h.textOf(.value));
    try h.key(.key_z, .{ .ctrl = true });
    try h.key(.key_y, .{ .ctrl = true });
    try std.testing.expectEqualStrings("2", try h.textOf(.value));
    try h.key(.key_z, .{ .ctrl = true });
    try h.key(.key_z, .{ .ctrl = true });
    try h.key(.key_z, .{ .ctrl = true });
    try std.testing.expectEqualStrings("0", try h.textOf(.value));

    try h.click(.edit);
    try std.testing.expect((try h.accessOf(.undo_item)).states.disabled);
    try std.testing.expect(!(try h.accessOf(.redo_item)).states.disabled);
    try std.testing.expectEqualStrings("Ctrl+Shift+Z", try h.textOf(.{ .redo_item, .detail }));
    try h.click(.redo_item);
    try std.testing.expectEqualStrings("1", try h.textOf(.value));
}
