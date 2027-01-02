//! How long a frame takes, for things apps do: change one row of a long page,
//! draw again with nothing changed, scroll a list of many thousands, and type
//! into a long text. No window and no GPU are needed.
//!
//! zig build bench -Doptimize=fast
//! zig build bench -Doptimize=fast -- changes     (only what has this in its name)
const std = @import("std");
const z = @import("zer0");
const s = z.style;

const rounds = 300;

/// A page of rows with words, a box to tick and a button, all in the view.
const Page = struct {
    const UI = z.UI(Page);
    pub const Key = union(enum) { list, row: u32, add: u32, keep: u32 };
    const rows = 150;

    counts: [rows]u32 = @splat(0),
    on: [rows]bool = @splat(false),

    pub fn view(self: *const Page, ui: *UI) UI.Node {
        var list = ui.beginScroll(.{ .key = .list, .style = s.grow().gap(1.5) });
        for (0..rows) |i| list.append(self.row(ui, @intCast(i)));
        return ui.col(.{ .style = s.fill().p(4).gap(2), .children = &.{
            ui.text(.{ .value = "Inventory", .style = s.text(.xl).font(.semibold) }),
            list.end(),
        } });
    }

    fn row(self: *const Page, ui: *UI, i: u32) UI.Node {
        return ui.row(.{
            .key = .{ .row = i },
            .style = s.gap(3).p(2).items(.center)
                .rounded(.md).border(.border).bg(.surface),
            .children = &.{
                ui.text(.{ .value = ui.fmt("Item number {d}", .{i}), .style = s.grow() }),
                ui.text(.{ .value = ui.fmt("{d} in stock", .{self.counts[i]}) }),
                ui.checkbox(.{
                    .key = .{ .keep = i },
                    .label = "Keep",
                    .on = self.on[i],
                    .onClick = ui.bind(flip, i),
                }),
                ui.button(.{
                    .key = .{ .add = i },
                    .label = "Add",
                    .onClick = ui.bind(add, i),
                }),
            },
        });
    }

    fn add(self: *Page, i: u32) void {
        self.counts[i] += 1;
    }

    fn flip(self: *Page, i: u32) void {
        self.on[i] = !self.on[i];
    }
};

/// Many more rows than fit, of which only those in sight are made.
const Long = struct {
    const UI = z.UI(Long);
    pub const Key = enum { list };

    pub fn view(_: *const Long, ui: *UI) UI.Node {
        return ui.list(.{
            .key = .list,
            .count = 100_000,
            .row_height = 28,
            .row = row,
            .style = s.fill(),
        });
    }

    fn row(_: *const Long, ui: *UI, i: usize) UI.Node {
        return ui.row(.{ .style = s.gap(2).px(3).items(.center), .children = &.{
            ui.text(.{ .value = ui.fmt("Row {d}", .{i}), .style = s.grow() }),
            ui.text(.{ .value = "ready", .style = s.fg(.muted) }),
        } });
    }
};

/// A text of two thousand lines being typed into.
const Writer = struct {
    const UI = z.UI(Writer);
    pub const Key = enum { text };

    text: z.TextBuffer(256 * 1024) = .{},

    pub fn view(self: *const Writer, ui: *UI) UI.Node {
        return ui.textArea(.{
            .key = .text,
            .label = "Text",
            .value = self.text.text(),
            .onChange = write,
            .rows = 30,
            .style = s.fill(),
        });
    }

    fn write(self: *Writer, text: []const u8) void {
        self.text.set(text);
    }
};

const Bench = struct {
    io: std.Io,
    gpa: std.mem.Allocator,
    allocations: usize = 0,
    /// Bytes held now, and the most held at once.
    live: usize = 0,
    peak: usize = 0,
    /// Only what has this in its name.
    only: []const u8 = "",

    fn allocator(self: *Bench) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{
            .alloc = alloc,
            .resize = resize,
            .remap = remap,
            .free = free,
        } };
    }

    fn alloc(raw: *anyopaque, n: usize, a: std.mem.Alignment, ra: usize) ?[*]u8 {
        const self: *Bench = @ptrCast(@alignCast(raw));
        self.allocations += 1;
        const got = self.gpa.rawAlloc(n, a, ra) orelse return null;
        self.held(n, 0);
        return got;
    }
    fn resize(raw: *anyopaque, m: []u8, a: std.mem.Alignment, n: usize, ra: usize) bool {
        const self: *Bench = @ptrCast(@alignCast(raw));
        if (!self.gpa.rawResize(m, a, n, ra)) return false;
        self.held(n, m.len);
        return true;
    }
    fn remap(raw: *anyopaque, m: []u8, a: std.mem.Alignment, n: usize, ra: usize) ?[*]u8 {
        const self: *Bench = @ptrCast(@alignCast(raw));
        const got = self.gpa.rawRemap(m, a, n, ra) orelse return null;
        self.held(n, m.len);
        return got;
    }
    fn free(raw: *anyopaque, m: []u8, a: std.mem.Alignment, ra: usize) void {
        const self: *Bench = @ptrCast(@alignCast(raw));
        self.gpa.rawFree(m, a, ra);
        self.held(0, m.len);
    }

    fn held(self: *Bench, more: usize, less: usize) void {
        self.live = self.live + more - less;
        self.peak = @max(self.peak, self.live);
    }

    /// Do `step` and a frame after it, and print the middle times.
    fn run(
        self: *Bench,
        name: []const u8,
        harness: *z.testing.Harness,
        ctx: anytype,
        comptime step: fn (@TypeOf(ctx), usize) anyerror!void,
    ) !void {
        if (std.mem.indexOf(u8, name, self.only) == null) return;
        const Profile = std.meta.Child(std.meta.Child(@FieldType(z.testing.Harness.Runtime, "profile")));
        // Build, layout, scene, upload, events and the whole of it.
        var times: [6][rounds]u64 = undefined;
        const before = self.allocations;
        const drawn_before = harness.rt.stats.frames_presented;
        for (0..rounds) |i| {
            var profile = Profile.init(self.io);
            harness.rt.profile = &profile;
            defer harness.rt.profile = null;
            const from = self.now();
            try @call(.never_inline, measured, .{ harness, ctx, step, i });
            times[5][i] = @intCast(self.now() - from);
            times[0][i] = profile.ns[1];
            times[1][i] = profile.ns[2];
            times[2][i] = profile.ns[3];
            times[3][i] = profile.ns[4];
            times[4][i] = profile.ns[0];
        }
        for (&times) |*all| std.mem.sort(u64, all, {}, std.sort.asc(u64));
        std.debug.print(
            "{s:<28} build {d:>5}  layout {d:>5}  scene {d:>5}  upload {d:>5}  frame {d:>5} us  {d:>4} allocs  {d:>3}% drawn\n",
            .{
                name,
                times[0][rounds / 2] / 1000,
                times[1][rounds / 2] / 1000,
                times[2][rounds / 2] / 1000,
                times[3][rounds / 2] / 1000,
                times[5][rounds / 2] / 1000,
                (self.allocations - before) / rounds,
                (harness.rt.stats.frames_presented - drawn_before) * 100 / rounds,
            },
        );
    }

    fn memory(self: *const Bench, what: []const u8) void {
        if (self.only.len != 0) return;
        std.debug.print("{s:<28} {d} KB held, {d} KB at most\n", .{ what, self.live / 1024, self.peak / 1024 });
    }

    /// One step and the frame after it, kept apart so that a profiler can
    /// count only this.
    fn measured(
        harness: *z.testing.Harness,
        ctx: anytype,
        comptime step: fn (@TypeOf(ctx), usize) anyerror!void,
        i: usize,
    ) !void {
        try step(ctx, i);
        try harness.advance(16);
    }

    fn now(self: *Bench) i64 {
        return @intCast(std.Io.Clock.awake.now(self.io).nanoseconds);
    }
};

pub fn main(init: std.process.Init) !void {
    var bench: Bench = .{ .io = init.io, .gpa = std.heap.smp_allocator };
    const gpa = bench.allocator();
    var args = init.minimal.args.iterate();
    _ = args.next();
    if (args.next()) |name| bench.only = name;

    var app = z.testing.application(gpa, init.io, .{});
    defer app.deinit();

    var page: Page = .{};
    const opening = bench.now();
    const on_page = z.testing.user(Page, try app.open(&page, .{ .width = 900, .height = 700 }));
    const opened = bench.now();
    var other: Page = .{};
    const second = try app.open(&other, .{ .width = 900, .height = 700 });
    std.debug.print("{s:<28} first {d} us, another {d} us\n", .{ "opening a window", @divTrunc(opened - opening, 1000), @divTrunc(bench.now() - opened, 1000) });
    second.close();
    const Change = struct { app: *z.Application, page: *Page };
    const change: Change = .{ .app = &app, .page = &page };
    try bench.run("a row of 150 changes", on_page.harness(), change, struct {
        fn step(c: Change, i: usize) !void {
            c.page.add(@intCast(i % 10));
            c.app.refresh();
        }
    }.step);
    try bench.run("the same page again", on_page.harness(), on_page.harness(), struct {
        fn step(h: *z.testing.Harness, _: usize) !void {
            h.rt.needs_paint = true;
        }
    }.step);
    try bench.run("a handler, nothing changes", on_page.harness(), &app, struct {
        fn step(a: *z.Application, _: usize) !void {
            a.refresh();
        }
    }.step);
    bench.memory("with a page of 150 rows");

    var long: Long = .{};
    const on_list = z.testing.user(Long, try app.open(&long, .{ .width = 900, .height = 700 }));
    try bench.run("scrolling 100 000 rows", on_list.harness(), on_list, struct {
        fn step(h: @TypeOf(on_list), _: usize) !void {
            try h.scroll(.list, 3);
        }
    }.step);
    try bench.run("a list, nothing changes", on_list.harness(), &app, struct {
        fn step(a: *z.Application, _: usize) !void {
            a.refresh();
        }
    }.step);
    bench.memory("and a list");

    const writer = try gpa.create(Writer);
    defer gpa.destroy(writer);
    writer.* = .{};
    const line = "A line of words, as long as lines in a letter tend to be.\n";
    for (0..2000) |i| @memcpy(writer.text.bytes[i * line.len ..][0..line.len], line);
    writer.text.len = 2000 * line.len;
    const window = try app.open(writer, .{ .width = 900, .height = 700 });
    const on_text = z.testing.user(Writer, window);
    try on_text.click(.text);
    try bench.run("typing in 2 000 lines", on_text.harness(), on_text.harness(), struct {
        fn step(h: *z.testing.Harness, _: usize) !void {
            try h.typeText("a");
        }
    }.step);
    bench.memory("and 2 000 lines of text");
    try drawing(&bench, &app);
}

/// A busy canvas with a single changing cell, as when a caret blinks.
const Grid = struct {
    const UI = z.UI(Grid);
    tick: u64 = 0,

    pub fn view(self: *const Grid, ui: *UI) UI.Node {
        return ui.canvas(.{
            .alt = "Grid",
            .style = s.fill(),
            .version = self.tick,
            .data = self.tick,
            .paint = paint,
        });
    }

    fn paint(canvas: *z.Canvas, tick: u64) void {
        for (0..2000) |i| {
            const x: f32 = @floatFromInt(i % 80 * 10);
            const y: f32 = @floatFromInt(i / 80 * 20);
            canvas.rect(.{
                .bounds = .init(x, y, 8, 16),
                .fill = .solid(if (i == 0 and tick % 2 == 0) .white else .hex(0x506080)),
            });
        }
    }
};

fn drawing(bench: *Bench, app: *z.Application) !void {
    // Keep a separate window so the texture updates don't change the page cases.
    var grid: Grid = .{};
    const window = try app.open(&grid, .{ .width = 800, .height = 500 });
    defer window.close();
    const harness = z.testing.user(Grid, window).harness();
    const Change = struct { grid: *Grid, window: *z.Window };
    const change: Change = .{ .grid = &grid, .window = window };
    try bench.run("canvas caret changes", harness, change, struct {
        fn step(c: Change, _: usize) !void {
            c.grid.tick += 1;
            c.window.refresh();
        }
    }.step);

    const size = 1024;
    const pixels = try bench.gpa.alloc(u8, size * size * 4);
    defer bench.gpa.free(pixels);
    @memset(pixels, 0);
    try window.setTexture(1, size, size, pixels);
    try harness.advance(16);
    const before = window.stats().texture_bytes;
    try bench.run("texture 16x16 patch", harness, window, struct {
        fn step(win: *z.Window, i: usize) !void {
            const patch: [16 * 16 * 4]u8 = @splat(@truncate(i + 1));
            try win.updateTexture(1, .{
                .x = 121,
                .y = 351,
                .width = 16,
                .height = 16,
                .pixels = &patch,
            });
        }
    }.step);
    const sent = window.stats().texture_bytes - before;
    if (sent != 0) std.debug.print("  {d} texture bytes/frame\n", .{sent / rounds});
}
