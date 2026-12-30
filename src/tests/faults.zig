//! The fault suite (spec 35, PLAN I.30): windows opened and closed, input
//! sent and background work finishing in random orders, under the testing
//! allocator, which fails the test on any leak. Each seed replays the same
//! order; several seeds cover many orders. Work still running when its
//! window closes is cancelled and waited for, so nothing reports to a window
//! that is gone.
const std = @import("std");
const testing = @import("../testing.zig");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const app_mod = @import("../app.zig");

const View = ui.View;
const a = std.testing.allocator;
const io = std.testing.io;

/// Sleep `ms` on the I/O implementation (a cancellation point), then report.
fn work(wio: std.Io, ms: u32, n: u32) u32 {
    wio.sleep(.fromMilliseconds(ms), .awake) catch return 0;
    return n * 2;
}

const Busy = struct {
    pub const Action = union(enum) { start, done: u32, tick, typed: []const u8, pick: usize, menu_item, dismiss };
    rev: reactive.Cell(u32),
    ui: ?app_mod.Ui(Action) = null,
    rng: std.Random.DefaultPrng = .init(1),
    started: u32 = 0,
    finished: u32 = 0,
    ticks: u32 = 0,
    text: [32]u8 = undefined,
    text_len: usize = 0,
    picked: ?usize = null,
    dialog: bool = false,

    pub fn init(graph: *reactive.Graph) !Busy {
        return .{ .rev = try reactive.Cell(u32).create(graph, 0) };
    }

    pub fn onStart(self: *Busy, handle: app_mod.Ui(Action)) !void {
        self.ui = handle;
        _ = handle.every(40, .tick);
    }

    pub fn view(self: *Busy, v: *View(Action)) !void {
        _ = try v.read(self.rev);
        var root = try v.column(.root, .{ .padding = .all(8), .gap = 6, .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        try root.button(.start, .{ .label = "Start", .activate = .start });
        try root.textField(.field, .{ .value = self.text[0..self.text_len], .change = .to(.typed) });
        try root.select(.size, .{ .options = &.{ "S", "M", "L" }, .selected = self.picked, .change = .to(.pick) });
        var bar = try root.menuBar(.bar, .{});
        if (try bar.menu(.file, .{ .label = "File" })) |m| {
            var menu = m;
            try menu.menuItem(.item, .{ .label = "Item", .activate = .menu_item });
        }
        var list = try root.scroll(.list, .{ .height = .{ .px = 60 } });
        for (0..12) |i| try list.button(i, .{ .label = "Row", .activate = .start });
        if (self.dialog) {
            var body = try root.dialog(.dlg, .{ .title = "Sure?", .dismiss = .dismiss });
            try body.button(.ok, .{ .label = "OK", .activate = .dismiss });
        }
        var buf: [48]u8 = undefined;
        try root.label(.status, std.fmt.bufPrint(&buf, "{d}/{d} {d}", .{ self.finished, self.started, self.ticks }) catch "", .{});
    }

    pub fn onAction(self: *Busy, act: Action) !void {
        switch (act) {
            .start => {
                self.started += 1;
                const ms = self.rng.random().uintLessThan(u32, 6);
                try self.ui.?.run(work, .{ io, ms, self.started }, .to(.done));
                if (self.started % 4 == 0) self.ui.?.toast(.{ .title = "Working", .duration_ms = 30 });
                if (self.started % 5 == 0) self.dialog = true;
            },
            .done => self.finished += 1,
            .tick => self.ticks += 1,
            .typed => |t| {
                self.text_len = @min(t.len, self.text.len);
                @memcpy(self.text[0..self.text_len], t[0..self.text_len]);
            },
            .pick => |i| self.picked = i,
            .menu_item => self.ui.?.announce("Item", false),
            .dismiss => self.dialog = false,
        }
        try self.rev.set(try self.rev.get() +% 1);
    }
};

const H = testing.Harness(Busy);

fn randomInput(h: *H, r: std.Random) !void {
    switch (r.uintLessThan(u8, 11)) {
        0, 1 => h.click(.{ .root, .start }) catch |e| try notShown(e),
        2 => h.click(.{ .root, .field }) catch |e| try notShown(e),
        3 => try h.typeText(if (r.boolean()) "ab" else "é"),
        4 => try h.key(switch (r.uintLessThan(u8, 5)) {
            0 => .tab,
            1 => .escape,
            2 => .enter,
            3 => .arrow_down,
            else => .backspace,
        }, .{ .shift = r.boolean() }),
        5 => h.click(.{ .root, .size }) catch |e| try notShown(e),
        6 => h.click(.{ .root, .file }) catch |e| try notShown(e),
        7 => h.scroll(.{ .root, .list }, @as(f32, @floatFromInt(r.intRangeAtMost(i8, -3, 3)))) catch |e| try notShown(e),
        8 => try h.advance(r.uintLessThan(u32, 120)),
        9 => try h.resize(.init(@floatFromInt(r.intRangeAtMost(u16, 120, 520)), @floatFromInt(r.intRangeAtMost(u16, 90, 420)))),
        else => try h.moveTo(.init(@floatFromInt(r.uintLessThan(u16, 500)), @floatFromInt(r.uintLessThan(u16, 400)))),
    }
}

/// A target hidden behind a dialog, scrolled away or squeezed out by a
/// small window is a normal outcome of random input, not a failure.
fn notShown(e: anyerror) !void {
    switch (e) {
        error.NotOnScreen, error.KeyNotFound, error.Hidden => {},
        else => return e,
    }
}

fn runSeed(seed: u64) !void {
    var prng: std.Random.DefaultPrng = .init(seed);
    const r = prng.random();
    var windows: [3]?*H = .{ null, null, null };
    defer for (&windows) |*slot| if (slot.*) |h| {
        h.deinit();
        a.destroy(h);
        slot.* = null;
    };
    var opened: usize = 0;
    var step: usize = 0;
    while (step < 60) : (step += 1) {
        const i = r.uintLessThan(usize, windows.len);
        if (windows[i]) |h| {
            if (r.uintLessThan(u8, 12) == 0) {
                // Close it, whatever it is doing: work in flight is cancelled.
                h.deinit();
                a.destroy(h);
                windows[i] = null;
            } else try randomInput(h, r);
        } else if (r.boolean()) {
            const h = try a.create(H);
            errdefer a.destroy(h);
            h.* = try H.init(a, io, .init(@floatFromInt(r.intRangeAtMost(u16, 160, 480)), @floatFromInt(r.intRangeAtMost(u16, 120, 360))));
            h.app().rng = .init(seed +% opened);
            opened += 1;
            windows[i] = h;
        }
    }
    // Let whatever is still running finish and report, then check each
    // window's books balance before it closes.
    for (windows) |slot| if (slot) |h| {
        h.rt.handle_core.tasks.group.await(io) catch {};
        try h.advance(50);
        try std.testing.expectEqual(h.app().started, h.app().finished);
    };
}

test "random orders of closing, input and background work leak nothing" {
    // A handful of seeds keeps `test-lib` quick; ZER0_FAULT_SEEDS=500 runs more.
    const seeds: u64 = if (std.c.getenv("ZER0_FAULT_SEEDS")) |v| std.fmt.parseInt(u64, std.mem.span(v), 10) catch 6 else 6;
    var seed: u64 = 1;
    while (seed <= seeds) : (seed += 1) {
        runSeed(seed) catch |err| {
            std.debug.print("fault suite failed with seed {d}\n", .{seed});
            return err;
        };
    }
}
