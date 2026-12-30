//! Authoring, state and async through the whole runtime (spec 03, 39, 40,
//! 41): actions as transactions, effects after commit, scope owners with
//! remembered state and mount hooks, resources, cancellable work, a graph
//! shared by two windows, diagnostics, commands, forms, settings and undo.
const std = @import("std");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const testing_mod = @import("../testing.zig");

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
