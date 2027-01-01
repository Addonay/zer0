//! An app and its tests in one file (`zig build run-testing`; the tests run
//! with `zig build test-small`). `z.testing` opens windows without a screen: a
//! user of one clicks, types, moves the clock and reads what is shown.
const Counter = struct {
    pub const Key = enum { count, more, less, load };
    const UI = z.UI(Counter);

    window: ?*z.Window = null,
    count: i64 = 0,
    loading: bool = false,
    seconds: u32 = 0,

    pub fn onOpen(self: *Counter, window: *z.Window) void {
        self.window = window;
        window.app.every(self, .tick, 1000, tick);
    }

    pub fn view(self: *const Counter, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3.5),
            .shortcuts = &.{
                .{ .key = .arrow_up, .repeats = true, .onPress = more },
                .{ .key = .arrow_down, .repeats = true, .onPress = less },
            },
            .children = &.{
                ui.number(.{
                    .key = .count,
                    .value = self.count,
                    .style = s.textPx(40).font(.semibold),
                }),
                ui.row(.{ .style = s.gap(2), .children = &.{
                    ui.button(.{
                        .key = .less,
                        .label = "Less",
                        .variant = .secondary,
                        .onClick = less,
                    }),
                    ui.button(.{ .key = .more, .label = "More", .onClick = more }),
                    ui.button(.{
                        .key = .load,
                        .label = "Load",
                        .variant = .secondary,
                        .busy = self.loading,
                        .onClick = UI.attempt(load),
                    }),
                } }),
                ui.text(.{
                    .value = ui.fmt(
                        "Open for {d} s. The up and down keys count too.",
                        .{self.seconds},
                    ),
                    .style = s.text(.sm).fg(.muted),
                }),
            },
        });
    }

    fn more(self: *Counter) void {
        self.count += 1;
    }

    fn less(self: *Counter) void {
        self.count -= 1;
    }

    fn tick(self: *Counter) void {
        self.seconds += 1;
    }

    fn load(self: *Counter) !void {
        try self.window.?.app.background(self, answer, .{}, loaded);
        self.loading = true;
    }

    /// Stands for a slow answer from a server. Runs on another thread.
    fn answer() i64 {
        return 100;
    }

    fn loaded(self: *Counter, count: i64) void {
        self.count = count;
        self.loading = false;
    }
};

const t = std.testing;

/// A window with a counter in it, and someone in front of it.
const Setup = struct {
    app: z.Application,
    counter: Counter = .{},
    user: z.testing.User(Counter) = undefined,

    fn start(self: *Setup) !void {
        self.* = .{ .app = z.testing.application(t.allocator, t.io, .{}) };
        const window = try self.app.open(&self.counter, .{ .width = 420, .height = 240 });
        self.user = z.testing.user(Counter, window);
    }
};

test "buttons and keys count" {
    var setup: Setup = undefined;
    try setup.start();
    defer setup.app.deinit();
    const user = setup.user;
    try user.click(.more);
    try user.click(.more);
    try user.click(.less);
    try t.expectEqualStrings("1", try user.textOf(.count));
    try user.press(.arrow_up, .{});
    try t.expectEqualStrings("2", try user.textOf(.count));
}

test "the clock only moves when the test says so" {
    var setup: Setup = undefined;
    try setup.start();
    defer setup.app.deinit();
    try setup.user.wait(3000);
    try t.expectEqual(3, setup.counter.seconds);
}

test "an answer from another thread arrives" {
    var setup: Setup = undefined;
    try setup.start();
    defer setup.app.deinit();
    try setup.user.click(.load);
    // How long the other thread takes is not up to the test; wait for it.
    for (0..2000) |_| {
        if (!setup.counter.loading) break;
        t.io.sleep(.fromMilliseconds(1), .awake) catch {};
        try setup.user.wait(1);
    }
    try t.expectEqualStrings("100", try setup.user.textOf(.count));
}

test "any run of presses ends at their sum" {
    for (0..10) |seed| {
        var setup: Setup = undefined;
        try setup.start();
        defer setup.app.deinit();
        var prng: std.Random.DefaultPrng = .init(seed);
        var expected: i64 = 0;
        for (0..20) |_| {
            const up = prng.random().boolean();
            try setup.user.click(if (up) .more else .less);
            expected += if (up) 1 else -1;
        }
        try t.expectEqual(expected, setup.counter.count);
    }
}
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-testing" });
    defer app.deinit();

    var counter: Counter = .{};
    _ = try app.open(&counter, .{ .title = "Testing", .width = 420, .height = 240 });
    try app.run();
}
