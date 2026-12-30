//! An app and its tests in one file (`zig build run-testing`; the tests run
//! with `zig build test-small`). `zer0.testing.Harness` runs the whole app
//! with no window: it clicks, types, moves the clock and reads what is shown.
const std = @import("std");
const zer0 = @import("zer0");

/// Stands for a slow answer from a server. Runs on another thread.
fn load() i64 {
    return 100;
}

const Counter = struct {
    pub const Action = union(enum) { more, less, load, loaded: i64, tick };

    ui: ?zer0.Ui(Action) = null,
    count: zer0.Cell(i64),
    loading: zer0.Cell(bool),
    seconds: zer0.Cell(u32),

    pub fn init(graph: *zer0.Graph) !Counter {
        return .{ .count = try .create(graph, 0), .loading = try .create(graph, false), .seconds = try .create(graph, 0) };
    }

    pub fn onStart(self: *Counter, ui: zer0.Ui(Action)) !void {
        self.ui = ui;
        _ = ui.every(1000, .tick);
    }

    pub fn view(self: *Counter, v: *zer0.View(Action)) !void {
        const loading = try v.read(self.loading);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .align_items = .center, .justify_content = .center, .gap = 14 });
        var buf: [48]u8 = undefined;
        try page.label(.count, try std.fmt.bufPrint(&buf, "{d}", .{try v.read(self.count)}), .{ .font_size = 40, .weight = 600 });
        var row = try page.row(.buttons, .{ .gap = 8 });
        try row.button(.less, .{ .label = "Less", .variant = .secondary, .activate = .less });
        try row.button(.more, .{ .label = "More", .activate = .more });
        try row.button(.load, .{ .label = "Load", .variant = .secondary, .busy = loading, .activate = .load });
        try page.label(.open_for, try std.fmt.bufPrint(&buf, "Open for {d} s. The up and down keys count too.", .{try v.read(self.seconds)}), .{ .color = .theme(.muted), .font_size = 13 });
    }

    pub fn onKeyEvent(self: *Counter, ev: zer0.KeyEvent) !bool {
        if (!ev.down) return false;
        try self.onAction(switch (ev.code) {
            .arrow_up => .more,
            .arrow_down => .less,
            else => return false,
        });
        return true;
    }

    pub fn onAction(self: *Counter, act: Action) !void {
        switch (act) {
            .more => try self.count.set(try self.count.get() + 1),
            .less => try self.count.set(try self.count.get() - 1),
            .load => {
                try self.loading.set(true);
                try self.ui.?.run(load, .{}, .to(.loaded));
            },
            .loaded => |n| {
                try self.count.set(n);
                try self.loading.set(false);
            },
            .tick => try self.seconds.set(try self.seconds.get() + 1),
        }
    }
};

pub const main = zer0.entry(Counter, .{ .title = "Testing", .app_id = "zer0-testing", .width = 420, .height = 240 });

const Harness = zer0.testing.Harness(Counter);

fn start() !Harness {
    return .init(std.testing.allocator, std.testing.io, .init(420, 240));
}

test "buttons and keys count" {
    var h = try start();
    defer h.deinit();
    try h.click(.more);
    try h.click(.more);
    try h.click(.less);
    try std.testing.expectEqualStrings("1", try h.textOf(.count));
    try h.key(.arrow_up, .{});
    try std.testing.expectEqualStrings("2", try h.textOf(.count));
}

test "the clock only moves when the test says so" {
    var h = try start();
    defer h.deinit();
    try h.advance(3000);
    try std.testing.expectEqual(3, try h.app().seconds.get());
}

test "an answer from another thread arrives as an action" {
    var h = try start();
    defer h.deinit();
    try h.click(.load);
    // How long the other thread takes is not up to the test; wait for it.
    for (0..2000) |_| {
        if (!try h.app().loading.get()) break;
        std.testing.io.sleep(.fromMilliseconds(1), .awake) catch {};
        try h.frame();
    }
    try std.testing.expectEqualStrings("100", try h.textOf(.count));
}

test "any run of presses ends at their sum" {
    for (0..10) |seed| {
        var h = try start();
        defer h.deinit();
        var prng: std.Random.DefaultPrng = .init(seed);
        var expected: i64 = 0;
        for (0..20) |_| {
            if (prng.random().boolean()) {
                try h.click(.more);
                expected += 1;
            } else {
                try h.click(.less);
                expected -= 1;
            }
        }
        try std.testing.expectEqual(expected, try h.app().count.get());
    }
}
