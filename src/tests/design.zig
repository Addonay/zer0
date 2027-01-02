//! Whole apps written as a user of zer0 writes them, used through
//! `zer0.testing`.
const std = @import("std");
const gpu = @import("gpu");
const z = @import("../root.zig");
const s = z.style;
const t = std.testing;

fn headless(options: z.Application.Options) z.Application {
    return z.testing.application(t.allocator, t.io, options);
}

const Counter = struct {
    const UI = z.UI(Counter);
    pub const Key = enum { value, plus, minus, reset };

    count: i32 = 0,

    pub fn view(self: *const Counter, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                ui.text(.{ .value = "Counter", .style = s.text(.sm).fg(.muted) }),
                ui.number(.{
                    .key = .value,
                    .value = self.count,
                    .style = s.text(.xl5).font(.bold).tabular(),
                }),
                ui.row(.{ .style = s.gap(2), .children = &.{
                    ui.button(.{ .key = .plus, .label = "Increment", .onClick = increment }),
                    ui.button(.{ .key = .minus, .label = "−", .onClick = decrement }),
                    ui.button(.{
                        .key = .reset,
                        .label = "Reset",
                        .onClick = reset,
                        .enabled = self.count != 0,
                        .variant = .ghost,
                    }),
                } }),
            },
            .shortcuts = &.{.{ .key = .key_r, .ctrl = true, .onPress = reset }},
        });
    }

    fn increment(self: *Counter) void {
        self.count += 1;
    }
    fn decrement(self: *Counter) void {
        self.count -= 1;
    }
    fn reset(self: *Counter) void {
        self.count = 0;
    }
};

test "design: a counter counts, and disabled buttons do nothing" {
    var app = headless(.{});
    defer app.deinit();
    var counter: Counter = .{};
    const user = z.testing.user(Counter, try app.open(&counter, .{}));
    try t.expectEqualStrings("0", try user.textOf(.value));
    try user.click(.reset);
    try user.click(.plus);
    try user.click(.plus);
    try user.click(.minus);
    try t.expectEqualStrings("1", try user.textOf(.value));
    try user.press(.key_r, .{ .ctrl = true });
    try t.expectEqualStrings("0", try user.textOf(.value));
}

test "design: windows on the same data follow each other" {
    var app = headless(.{});
    defer app.deinit();
    var counter: Counter = .{};
    const first = z.testing.user(Counter, try app.open(&counter, .{}));
    const other = try app.open(&counter, .{ .width = 300, .theme = .{
        .components = .{ .button = .{ .radius = .sm } },
    } });
    const second = z.testing.user(Counter, other);
    try first.click(.plus);
    try t.expectEqualStrings("1", try second.textOf(.value));
    other.close();
    try t.expect(other.closed);
    other.close();
    other.setTitle("gone");
    try first.click(.plus);
    try t.expectEqual(2, counter.count);
    try t.expectError(error.WindowClosed, second.textOf(.value));
}

/// Everything a form is made of.
const Form = struct {
    const UI = z.UI(Form);
    pub const Key = union(enum) { name, loud, volume, pick, save, picked: usize, status, part };

    app: *z.Application,
    name: z.TextBuffer(16) = .{},
    loud: bool = false,
    volume: f32 = 0.1,
    picked: ?usize = null,
    pair: u32 = 0,
    saved: bool = false,
    failed: ?anyerror = null,
    status: []const u8 = "",
    nested: ?Nested = .{},

    pub fn view(self: *const Form, ui: *UI) UI.Node {
        var col = ui.beginCol(.{ .style = s.fill().p(4).gap(2) });
        col.append(ui.input(.{
            .key = .name,
            .label = "Name",
            .value = self.name.text(),
            .onChange = rename,
            .onSubmit = UI.attempt(save),
        }));
        col.append(ui.toggle(.{ .key = .loud, .label = "Loud", .on = self.loud, .onClick = flip }));
        col.append(ui.slider(.{
            .key = .volume,
            .label = "Volume",
            .value = self.volume,
            .onChange = ui.bind(setVolume, 7),
        }));
        col.append(ui.select(.{
            .key = .pick,
            .label = "Pick",
            .options = &.{ "a", "b" },
            .selected = self.picked,
        }));
        for (0..3) |i| col.append(ui.button(.{
            .key = .{ .picked = i },
            .label = ui.fmt("Pick {d}", .{i}),
            .selected = self.picked == i,
            .onClick = ui.bind(pick, .{ i, 10 }),
            .variant = .outline,
        }));
        col.append(ui.button(.{ .key = .save, .label = "Save", .onClick = ui.bind(saveAs, 3) }));
        col.append(ui.text(.{ .key = .status, .value = self.status, .style = s.p(2).wrap() }));
        if (self.nested) |*nested| col.append(ui.component(nested));
        return col.end();
    }

    fn rename(self: *Form, text: []const u8) void {
        self.name.set(text);
    }
    fn flip(self: *Form) void {
        self.loud = !self.loud;
    }
    fn setVolume(self: *Form, scale: u8, value: f32) void {
        self.volume = value * @as(f32, @floatFromInt(scale));
    }
    fn pick(self: *Form, index: usize, by: u32) void {
        self.picked = index;
        self.pair = by;
    }
    fn save(self: *Form) !void {
        self.saved = true;
    }
    fn saveAs(_: *Form, _: u8) !void {
        return error.DiskFull;
    }
    pub fn onError(self: *Form, err: anyerror) void {
        self.failed = err;
        self.status = "Failed";
        self.app.after(self, .status, 1000, calm);
    }
    fn calm(self: *Form) void {
        self.status = "";
    }

    const Nested = struct {
        const NestedUI = z.UI(Nested);
        pub const Key = enum { tap };
        taps: u32 = 0,

        pub fn view(self: *const Nested, ui: *NestedUI) NestedUI.Node {
            return ui.button(.{
                .key = .tap,
                .label = ui.fmt("{d}", .{self.taps}),
                .onClick = tap,
            });
        }
        fn tap(self: *Nested) void {
            self.taps += 1;
        }
    };
};

test "design: fields, sliders, bound and fallible handlers, and components" {
    var app = headless(.{ .theme = &z.dark });
    defer app.deinit();
    var form: Form = .{ .app = &app };
    const user = z.testing.user(Form, try app.open(&form, .{}));

    try user.click(.name);
    try t.expect(try user.isFocused(.name));
    try user.write("Ada");
    try t.expectEqualStrings("Ada", form.name.text());
    try user.press(.enter, .{});
    try t.expect(form.saved);

    try user.click(.loud);
    try t.expect(form.loud);
    try user.click(.volume);
    try t.expectApproxEqAbs(3.5, form.volume, 0.4);
    try user.click(.{ .picked = 2 });
    try t.expectEqual(2, form.picked.?);
    try t.expectEqual(10, form.pair);

    // The component's own keys and state.
    try user.harness().click(".tap");
    try t.expectEqual(1, form.nested.?.taps);
    try t.expectEqualStrings("1", try user.harness().textOf(".tap"));
}

test "design: an error reaches onError, and a timer starts over" {
    var app = headless(.{});
    defer app.deinit();
    var form: Form = .{ .app = &app };
    const user = z.testing.user(Form, try app.open(&form, .{}));
    try user.click(.save);
    try t.expectEqual(error.DiskFull, form.failed.?);
    try t.expectEqualStrings("Failed", try user.textOf(.status));
    try user.wait(700);
    try user.click(.save);
    try user.wait(700);
    try t.expectEqualStrings("Failed", form.status);
    try user.wait(400);
    try t.expectEqualStrings("", form.status);
    try app.clipboard.writeText("copied");
    try t.expectEqualStrings("copied", app.clipboard.text.items);
}

test "design: the timer of a component that went away does not go off" {
    var app = headless(.{});
    defer app.deinit();
    var form: Form = .{ .app = &app };
    const user = z.testing.user(Form, try app.open(&form, .{}));
    const nested = &form.nested.?;
    app.every(nested, .tick, 100, Form.Nested.tap);
    try user.wait(350);
    try t.expect(nested.taps >= 2);
    form.nested = null;
    app.refresh();
    try user.wait(300);
    try t.expectEqual(0, app.timers.items.len);
}

/// A long list whose rows draw and press.
const Rows = struct {
    const UI = z.UI(Rows);
    pub const Key = union(enum) { all, row: usize };

    count: usize = 10_000,
    made: usize = 0,
    pressed: ?usize = null,

    pub fn view(self: *const Rows, ui: *UI) UI.Node {
        return ui.list(.{
            .key = .all,
            .label = "Rows",
            .count = self.count,
            .row_height = 30,
            .row = one,
            .style = s.fill().text(.xs),
        });
    }

    fn one(self: *const Rows, ui: *UI, index: usize) UI.Node {
        @constCast(self).made += 1;
        return ui.button(.{
            .key = .{ .row = index },
            .label = ui.fmt("Row {d}", .{index}),
            .onClick = ui.bind(press, index),
            .variant = .bare,
            .content = ui.row(.{ .style = s.gap(2), .children = &.{
                ui.canvas(.{ .alt = "", .style = s.size(4), .data = index, .paint = dot }),
                ui.text(.{ .value = ui.fmt("Row {d}", .{index}) }),
            } }),
        });
    }

    fn dot(canvas: *z.Canvas, index: usize) void {
        const color: z.Color = if (index % 2 == 0) .hex(0xff0000) else canvas.themed(.text);
        canvas.circle(.{ .center = .init(8, 8), .radius = 4, .fill = .solid(color) });
    }

    fn press(self: *Rows, index: usize) void {
        self.pressed = index;
    }
};

test "design: a list makes only the rows in sight, and frees what they drew with" {
    var app = headless(.{});
    defer app.deinit();
    var rows: Rows = .{};
    const window = try app.open(&rows, .{ .height = 300 });
    const user = z.testing.user(Rows, window);
    try t.expect(rows.made < 100);
    try user.click(.{ .row = 3 });
    try t.expectEqual(3, rows.pressed.?);
    try t.expectEqual(30, (try user.rectOf(.{ .row = 3 })).size.height);
    for (0..60) |_| try user.harness().scroll(".all", 20);
    try t.expect(!try user.isShown(.{ .row = 3 }));
    for (0..200) |_| {
        app.refresh();
        try user.wait(16);
    }
    // What is in sight and what is kept until the next sweep, not 200 times it.
    try t.expect(window.keeper.items.items.len < 300);
}

/// One of everything, for what has no test of its own.
const Everything = struct {
    const UI = z.UI(Everything);

    pub fn view(_: *const Everything, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill(), .children = &.{
            ui.titleBar(.{ .style = s.h(10), .children = &.{
                ui.svg(.{
                    .src = .bytes("<svg viewBox='0 0 4 4'><path d='M0 0h4v4z'/></svg>"),
                    .decorative = true,
                    .tint = .primary,
                    .style = s.size(4),
                }),
                ui.spacer(),
                ui.divider(.vertical),
                ui.windowControls(.{ .size = .compact }),
            } }),
            ui.scroll(.{ .style = s.grow().p(4).gap(2), .children = &.{
                ui.text(.{
                    .value = "Long words that go on over more than one line of it",
                    .style = s.w(20).lines(2).italic().face(.mono).tracking(0.02),
                }),
                ui.stack(.{ .style = s.size(20).shadow(.md).ring(1, .border), .children = &.{
                    ui.box(.{ .style = s.size(4).absolute(.{ .right = 2, .top = 2 }).bg(.sky_400) }),
                } }),
                ui.checkbox(.{ .label = "Check", .on = true }),
                ui.radio(.{ .label = "Radio", .on = false }),
                ui.numberField(.{ .label = "Size", .value = 3 }),
                ui.progress(.{ .label = "Done", .value = 0.3 }),
                ui.textArea(.{ .label = "Notes", .value = "a\nb" }),
                ui.menu(.{ .label = "More", .items = &.{.{ .label = "Do", .onClick = noop }} }),
                ui.chart(.{
                    .title = "Visits",
                    .kind = .bar,
                    .x = .{ .labels = &.{ "Mon", "Tue" } },
                    .series = &.{.{ .name = "New", .values = &.{ 3, -1 } }},
                    .style = s.h(40),
                }),
                ui.chart(.{
                    .title = "Broken",
                    .series = &.{.{ .name = "None", .values = &.{} }},
                }),
                ui.graph(.{
                    .title = "Routing",
                    .nodes = &.{ .{ .id = "in", .x = 0, .y = 0 }, .{ .id = "out", .x = 1, .y = 1 } },
                    .edges = &.{.{ .from = "in", .to = "out" }},
                }),
                ui.button(.{ .key = .name("go"), .label = "Go", .onClick = noop }),
                ui.button(.{ .label = "Add", .icon = .plus, .tip = "Add one", .onClick = noop }),
            } }),
            ui.dialog(.{ .title = "Sure?", .onDismiss = noop, .children = &.{
                ui.text(.{ .value = "It cannot be undone" }),
            } }),
        } });
    }

    fn noop(_: *Everything) void {}
};

test "design: every part builds, in light and dark" {
    // The broken chart is reported on purpose.
    t.log_level = .err;
    var app = headless(.{});
    defer app.deinit();
    var all: Everything = .{};
    const user = z.testing.user(Everything, try app.open(&all, .{ .titlebar = .custom }));
    try user.wait(50);
    app.setTheme(&z.dark);
    try user.wait(50);
    try user.harness().expectShown(".go");
}

test "design: work in the background reports to the app" {
    const Work = struct {
        const Self = @This();
        sum: u32 = 0,

        pub fn view(_: *const Self, ui: *z.UI(Self)) z.Node {
            return ui.text(.{ .value = "working" });
        }
        fn add(a: u32, b: u32) !u32 {
            return a + b;
        }
        fn added(self: *Self, result: anyerror!u32) void {
            self.sum = result catch 0;
        }
    };
    var app = headless(.{});
    defer app.deinit();
    var work: Work = .{};
    try t.expectError(error.NoWindow, app.background(&work, Work.add, .{ 1, 2 }, Work.added));
    const user = z.testing.user(Work, try app.open(&work, .{}));
    try app.background(&work, Work.add, .{ 1, 2 }, Work.added);
    for (0..200) |_| {
        if (work.sum != 0) break;
        try t.io.sleep(.fromMilliseconds(5), .awake);
        try user.wait(1);
    }
    try t.expectEqual(3, work.sum);
}

const CustomLooks = struct {
    card: z.LookWith(struct { playing: z.LookState = .{} }) = .{},
};

const day = z.light.with(.of(CustomLooks, .{
    .custom = .{ .card = .{ .background = .surface, .padding = .{ .all = 10 } } },
}));
const night = z.dark.with(.{ .spacing = 10 });

const Themed = struct {
    const UI = z.UI(Themed);
    pub const Custom = CustomLooks;
    pub const Key = enum { plain, inside, small, regular, card, level, more };

    level: f32 = 0,
    open: bool = false,

    pub fn view(self: *const Themed, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.items(.start), .children = &.{
            ui.box(.{ .key = .plain, .style = s.size(4) }),
            ui.theme(.{ .theme = &night, .content = ui.col(.{ .children = &.{
                ui.box(.{ .key = .inside, .style = s.size(4) }),
                ui.text(.{ .value = "Dark in here" }),
            } }) }),
            ui.button(.{ .key = .small, .label = "Small", .size = .sm }),
            ui.button(.{ .key = .regular, .label = "Large", .size = .lg }),
            ui.box(.{ .key = .card, .style = ui.style(.card).with(ui.style(.{ .card, .playing })) }),
            ui.accordion(.{
                .key = .more,
                .title = "More",
                .open = self.open,
                .onToggle = turn,
                .content = if (self.open) ui.text(.{ .value = "Inside" }) else .empty,
            }),
            ui.slider(.{
                .key = .level,
                .label = "Level",
                .value = 0,
                .onChange = setLevel,
                .style = s.wPx(200),
            }),
        } });
    }

    fn turn(self: *Themed) void {
        self.open = !self.open;
    }
    fn setLevel(self: *Themed, value: f32) void {
        self.level = value;
    }
};

test "design: a theme for a part, sizes, and looks of the app's own" {
    var app = headless(.{ .theme = &day });
    defer app.deinit();
    var themed: Themed = .{};
    const window = try app.open(&themed, .{});
    const user = z.testing.user(Themed, window);
    try t.expectEqual(16, (try user.rectOf(.plain)).size.width);
    try t.expectEqual(40, (try user.rectOf(.inside)).size.width);
    try t.expectEqual(28, (try user.rectOf(.small)).size.height);
    try t.expectEqual(44, (try user.rectOf(.regular)).size.height);
    try t.expectEqual(20, (try user.rectOf(.card)).size.height);

    try user.click(.level);
    try t.expectApproxEqAbs(0.5, themed.level, 0.06);
    try user.click(.more);
    try t.expect(themed.open);

    // Building again finds the theme that is there.
    for (0..5) |_| {
        app.refresh();
        _ = try user.rectOf(.plain);
    }
    try t.expectEqual(1, window.scopes.items.len);
}

test "design: a theme file is used, watched, and may be wrong" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path = try std.fmt.bufPrint(&buffer, ".zig-cache/tmp/{s}/mine.zon", .{tmp.sub_path});
    const write = struct {
        fn write(dir: std.Io.Dir, text: []const u8) !void {
            try dir.writeFile(t.io, .{ .sub_path = "mine.zon", .data = text });
        }
    }.write;
    try write(tmp.dir, ".{ .spacing = 6, .custom = .{ .card = .{ .padding = .{ .all = 3 } } } }");

    var app = headless(.{ .theme = &day });
    defer app.deinit();
    var themed: Themed = .{};
    const user = z.testing.user(Themed, try app.open(&themed, .{}));
    try app.loadTheme(path, .{ .watch = true });
    try t.expectEqual(24, (try user.rectOf(.plain)).size.width);
    try t.expectEqual(6, (try user.rectOf(.card)).size.height);

    // A file that is saved half done changes nothing.
    try write(tmp.dir, ".{ .spacing = ");
    try user.wait(600);
    try t.expectEqual(24, (try user.rectOf(.plain)).size.width);
    try write(tmp.dir, ".{ .spacing = 8 }");
    try user.wait(600);
    try t.expectEqual(32, (try user.rectOf(.plain)).size.width);
    try t.expectError(error.FileNotFound, app.loadTheme("no/such.zon", .{}));
}

test "design: themes come from files and build on each other" {
    const base = comptime z.Theme.of(CustomLooks, @import("themes/base.zon"));
    const alone: z.Theme = @import("themes/dark.zon");
    const both = comptime base.with(@import("themes/dark.zon"));
    try t.expect(alone.isDark() and both.isDark() and !base.isDark());
    try t.expectEqualStrings("dark", both.name);
    try t.expectEqual(5, both.complete().step());
    try t.expectEqual(12, both.custom(CustomLooks).card.padding.all.?);
}

const Hint = struct {
    const UI = z.UI(Hint);

    words: []const u8 = "Short",

    pub fn view(self: *const Hint, ui: *UI) UI.Node {
        return ui.stack(.{ .style = s.fill(), .children = &.{
            ui.button(.{ .key = .name("more"), .label = "More", .onClick = more }),
            ui.row(.{
                .style = s.absolute(.{ .left = 0, .right = 0, .bottom = 12 })
                    .justify(.center),
                .children = &.{ui.text(.{
                    .key = .name("hint"),
                    .value = self.words,
                    .style = s.px(4).py(1).rounded(.lg).bg(.surface),
                })},
            }),
        } });
    }

    fn more(self: *Hint) void {
        self.words = "A good many more words than there were before";
    }
};

test "design: text in a box is measured again when it changes" {
    var app = headless(.{});
    defer app.deinit();
    var hint: Hint = .{};
    const user = z.testing.user(Hint, try app.open(&hint, .{}));
    const short = (try user.rectOf(.name("hint"))).size.width;
    try user.click(.name("more"));
    const long = (try user.rectOf(.name("hint"))).size.width;
    try t.expect(long > short * 3);
}

const Places = struct {
    pub const Key = enum { list, side, table, note, outer };
    const UI = z.UI(Places);

    pub fn view(_: *const Places, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().p(5),
            .children = &.{
                ui.row(.{ .key = .outer, .style = s.grow().gap(2), .children = &.{
                    ui.list(.{
                        .key = .list,
                        .count = 500,
                        .row_height = 30,
                        .row = row,
                        .style = s.grow(),
                    }),
                    ui.col(.{ .key = .side, .style = s.w(40) }),
                } }),
                ui.col(.{
                    .style = s.items(.start),
                    .children = &.{
                        // Its parent is as high as what is in it, so this keeps its own.
                        ui.col(.{ .key = .note, .style = s.grow(), .children = &.{
                            ui.text(.{ .value = "Kept" }),
                        } }),
                        ui.table(.{
                            .key = .table,
                            .columns = &.{.{ .title = "Name" }},
                            .count = 9,
                            .cell = cell,
                            .style = s.wPx(200).hPx(90),
                        }),
                    },
                }),
            },
        });
    }

    fn row(_: *const Places, ui: *UI, index: usize) UI.Node {
        return ui.text(.{ .value = ui.fmt("Row {d}", .{index}) });
    }

    fn cell(_: *const Places, ui: *UI, index: usize, _: usize) UI.Node {
        return ui.text(.{ .value = ui.fmt("Cell {d}", .{index}) });
    }
};

test "design: what grows shares a known size, and keeps its own in an unknown one" {
    var app = headless(.{});
    defer app.deinit();
    var places: Places = .{};
    const window = try app.open(&places, .{ .width = 600, .height = 400 });
    const user = z.testing.user(Places, window);
    const outer = try user.rectOf(.outer);
    try t.expectEqual(90, (try user.rectOf(.table)).size.height);
    try t.expect((try user.rectOf(.note)).size.height >= 16);
    // 500 rows do not push the table out of the window.
    try t.expect(outer.size.height < 260);
    try t.expectEqual(outer.size.height, (try user.rectOf(.list)).size.height);
}

const Letters = struct {
    pub const Key = enum { usual, tall, typed, typed_tall };
    const UI = z.UI(Letters);

    pub fn view(_: *const Letters, ui: *UI) UI.Node {
        const look = s.textPx(20);
        return ui.col(.{ .style = s.fill().items(.start), .children = &.{
            ui.text(.{ .key = .usual, .value = "a", .style = look }),
            ui.text(.{ .key = .tall, .value = "a", .style = look.leading(2) }),
            ui.textArea(.{
                .key = .typed,
                .label = "Usual",
                .value = "",
                .style = look.p(0),
            }),
            ui.textArea(.{
                .key = .typed_tall,
                .label = "Tall",
                .value = "",
                .style = look.p(0).leading(2).face(.mono),
            }),
        } });
    }
};

test "design: lines are as far apart as the style says" {
    var app = headless(.{});
    defer app.deinit();
    var letters: Letters = .{};
    const user = z.testing.user(Letters, try app.open(&letters, .{}));
    try t.expectEqual(25, (try user.rectOf(.usual)).size.height);
    try t.expectEqual(40, (try user.rectOf(.tall)).size.height);
    try t.expectEqual(100, (try user.rectOf(.typed)).size.height);
    try t.expectEqual(160, (try user.rectOf(.typed_tall)).size.height);
}

const Piled = struct {
    pub const Key = enum { pile, under, over, corner };
    const UI = z.UI(Piled);

    pub fn view(_: *const Piled, ui: *UI) UI.Node {
        return ui.stack(.{ .key = .pile, .style = s.sizePx(200), .children = &.{
            ui.box(.{ .key = .under, .style = s.fill() }),
            ui.box(.{ .key = .over, .style = s.fill() }),
            ui.box(.{
                .key = .corner,
                .style = s.sizePx(20).absolute(.{ .right = 0, .bottom = 0 }),
            }),
        } });
    }
};

test "what is in a stack is on top of each other" {
    var app = z.testing.application(t.allocator, t.io, .{});
    defer app.deinit();
    var piled: Piled = .{};
    const user = z.testing.user(Piled, try app.open(&piled, .{}));
    const pile = try user.rectOf(.pile);
    try t.expectEqual(pile, try user.rectOf(.under));
    try t.expectEqual(pile, try user.rectOf(.over));
    try t.expectEqual(pile.right(), (try user.rectOf(.corner)).right());
}

/// A line of text that is drawn by hand, as in an editor.
const Drawn = struct {
    const UI = z.UI(Drawn);
    pub const Key = enum { page, paper, other };

    text: [64]u8 = undefined,
    len: usize = 0,
    making: [16]u8 = undefined,
    made: usize = 0,
    scrolled: f32 = 0,
    notches: f32 = 0,
    pressed: u32 = 0,
    keys: u32 = 0,
    outer: f32 = 0,
    painted: bool = false,

    pub fn view(self: *Drawn, ui: *UI) UI.Node {
        return ui.col(.{
            .key = .page,
            .pointer = .{ .onWheel = outerWheel },
            .style = s.p(5).gap(2),
            .children = &.{
                ui.canvas(.{
                    .key = .paper,
                    .alt = "Paper",
                    .data = self,
                    .paint = paint,
                    .style = s.size(50),
                    .pointer = UI.Pointer{ .onDown = press, .onWheel = wheel },
                    .keyboard = UI.Keyboard{ .onDown = key, .instead = true },
                    .typing = UI.Typing{
                        .onText = typed,
                        .onCompose = compose,
                        .onDelete = delete,
                        .caret = .init(@floatFromInt(self.len * 8), 4, 2, 18),
                        .purpose = .terminal,
                        .around = .{ .text = self.text[0..self.len], .caret = @intCast(self.len) },
                    },
                }),
                ui.button(.{ .key = .other, .label = "Other" }),
            },
        });
    }

    fn paint(canvas: *z.Canvas, self: *Drawn) void {
        const box: z.Rect = .init(0, 0, 40, 20);
        canvas.shadow(.{ .bounds = box, .color = .hex(0x000000), .blur = 8, .radius = 4 });
        canvas.rect(.{ .bounds = box, .fill = .solid(.hex(0xffffff)), .corners = .{ 4, 0, 4, 0 } });
        var outline = canvas.path();
        outline.rect(box, 4);
        outline.stroke(.{ .color = .hex(0x000000) });
        canvas.text(.{
            .at = .init(0, 0),
            .value = self.text[0..self.len],
            .color = .hex(0x000000),
            .font = .mono,
            .italic = true,
        });
        canvas.image(.{
            .src = .{ .texture = 1 },
            .bounds = box,
            .part = .{ 0, 0, 0.5, 0.5 },
            .opacity = 0.5,
            .radius = 3,
        });
        self.painted = true;
    }

    fn press(self: *Drawn, _: z.PointerInfo) void {
        self.pressed += 1;
    }
    fn wheel(self: *Drawn, info: z.WheelInfo) void {
        self.scrolled += info.dy;
        self.notches += info.notches_y;
    }
    fn outerWheel(self: *Drawn, info: z.WheelInfo) void {
        self.outer += info.dy;
    }
    fn key(self: *Drawn, _: z.KeyInfo) void {
        self.keys += 1;
    }
    fn typed(self: *Drawn, text: []const u8) void {
        @memcpy(self.text[self.len..][0..text.len], text);
        self.len += text.len;
    }
    fn compose(self: *Drawn, composition: z.Composition) void {
        @memcpy(self.making[0..composition.text.len], composition.text);
        self.made = composition.text.len;
    }
    fn delete(self: *Drawn, what: z.TextDelete) void {
        self.len -= what.before;
    }
};

test "design: a canvas takes the wheel, typed text and input methods" {
    var app = headless(.{});
    defer app.deinit();
    var drawn: Drawn = .{};
    const window = try app.open(&drawn, .{});
    const user = z.testing.user(Drawn, window);
    const runtime = user.harness().rt;

    // Nothing has the focus yet, so typing goes nowhere.
    try user.write("lost");
    try t.expectEqual(0, drawn.len);

    // `instead` of the keyboard leaves the pointer alone: a press focuses.
    try user.click(.paper);
    try t.expectEqual(1, drawn.pressed);
    try t.expect(try user.isFocused(.paper));
    try t.expect(drawn.painted);

    try user.write("né 語");
    try t.expectEqualStrings("né 語", drawn.text[0..drawn.len]);
    try user.press(.tab, .{});
    try t.expectEqual(1, drawn.keys);
    try t.expect(try user.isFocused(.paper));

    // What the input method is told, in the window's pixels.
    try t.expect(runtime.takesText());
    const state = runtime.focusedInputImeOptions().?;
    try t.expectEqual(.terminal, state.purpose);
    try t.expectEqualStrings("né 語", state.surrounding);
    try t.expectEqual(7, state.cursor);
    const paper = try user.rectOf(.paper);
    try t.expectEqual(paper.origin.x + 7 * 8, state.caret.x);
    try t.expectEqual(paper.origin.y + 4, state.caret.y);

    try user.compose("に");
    try t.expectEqualStrings("に", drawn.making[0..drawn.made]);
    try t.expect(runtime.isComposing());
    try runtime.handleDeleteSurrounding(.{ .before = 3, .after = 0 });
    try t.expectEqualStrings("né ", drawn.text[0..drawn.len]);
    // Going elsewhere drops what was being made.
    try user.click(.other);
    try t.expectEqual(0, drawn.made);
    try t.expect(!runtime.takesText());

    try user.scroll(.paper, 2);
    try t.expectEqual(80, drawn.scrolled);
    try t.expectEqual(2, drawn.notches);
    try t.expectEqual(0, drawn.outer);
    try user.scroll(.other, 1);
    try t.expectEqual(40, drawn.outer);
}

test "design: words are measured as they are drawn" {
    var app = headless(.{});
    defer app.deinit();
    var drawn: Drawn = .{};
    const window = try app.open(&drawn, .{});
    try t.expectEqual(0, window.measureText(.{ .value = "" }).width);
    const one = window.measureText(.{ .value = "wide" });
    // Without a font on this machine nothing has a size.
    if (one.width == 0) return error.SkipZigTest;
    const two = window.measureText(.{ .value = "widewide" });
    try t.expectApproxEqAbs(one.width * 2, two.width, 1);
    const large = window.measureText(.{ .value = "wide", .size = 28 });
    try t.expectApproxEqAbs(one.width * 2, large.width, 1);
    const wrapped = window.measureText(.{ .value = "wide wide", .max_width = one.width + 4 });
    try t.expectApproxEqAbs(one.height * 2, wrapped.height, 1);
}

const Told = struct {
    const UI = z.UI(Told);
    pub const Key = enum { state };

    window: ?*z.Window = null,
    focused: ?bool = null,
    scale: f32 = 0,
    gone: u32 = 0,
    others: u32 = 0,
    asked: u32 = 0,

    pub fn onOpen(self: *Told, window: *z.Window) void {
        self.window = window;
    }
    pub fn onFocus(self: *Told, focused: bool) void {
        self.focused = focused;
    }
    pub fn onScale(self: *Told, scale: f32) void {
        self.scale = scale;
    }
    pub fn onDesktopGone(self: *Told) void {
        self.gone += 1;
    }
    pub fn onCloseRequested(self: *Told) bool {
        self.asked += 1;
        return false;
    }
    pub fn onEvent(self: *Told, _: z.WindowEvent) void {
        self.others += 1;
    }

    pub fn view(self: *const Told, ui: *UI) UI.Node {
        const focused = if (self.window) |window| window.isFocused() else true;
        return ui.text(.{ .key = .state, .value = if (focused) "here" else "away" });
    }
};

test "design: an app hears of focus, scale and the end of the desktop" {
    var app = headless(.{});
    defer app.deinit();
    var told: Told = .{};
    const window = try app.open(&told, .{});
    const user = z.testing.user(Told, window);
    try t.expectEqualStrings("here", try user.textOf(.state));
    try t.expectEqual(null, told.focused);

    // The view follows by itself.
    try user.focusWindow(false);
    try t.expectEqual(false, told.focused);
    try t.expectEqualStrings("away", try user.textOf(.state));
    try user.focusWindow(true);
    try t.expectEqual(true, told.focused);
    try t.expectEqualStrings("here", try user.textOf(.state));

    // Another size alone is not another scale.
    const host = &user.harness().rt.app;
    const size: @import("../os/types.zig").Event.Resize = .{
        .logical = .{ .width = 300, .height = 200 },
        .pixels = .{ .width = 300, .height = 200 },
        .scale = 1,
    };
    try host.onOsEvent(.{ .data = .{ .resized = size } });
    try t.expectEqual(0, told.scale);
    var larger = size;
    larger.scale = 1.5;
    try host.onOsEvent(.{ .data = .{ .resized = larger } });
    try t.expectEqual(1.5, told.scale);
    try t.expectEqual(1.5, window.scale());

    try host.onOsEvent(.{ .data = .desktop_gone });
    try t.expectEqual(1, told.gone);
    try t.expectEqual(0, told.asked);
    try t.expectEqual(0, told.others);
    try t.expect(!window.blursBehind());
}

/// An app that has its `Application` in itself, at the same address.
const Whole = extern struct {
    const UI = z.UI(Whole);
    pub const Key = enum(c_int) { count };

    app: [@sizeOf(z.Application)]u8 align(@alignOf(z.Application)) = undefined,
    count: u32 = 0,

    fn application(self: *Whole) *z.Application {
        return @ptrCast(&self.app);
    }
    pub fn view(self: *const Whole, ui: *UI) UI.Node {
        return ui.number(.{ .key = .count, .value = self.count });
    }
    fn more(self: *Whole) void {
        self.count += 1;
    }
    fn nothing() void {}
};

test "design: a root that starts with its application is shown anew" {
    var whole: Whole = .{};
    const app = whole.application();
    app.* = headless(.{});
    defer app.deinit();
    const user = z.testing.user(Whole, try app.open(&whole, .{}));
    try t.expectEqualStrings("0", try user.textOf(.count));
    app.after(&whole, .more, 100, Whole.more);
    try user.wait(150);
    try t.expectEqualStrings("1", try user.textOf(.count));
}

test "design: work in the background may return nothing" {
    var app = headless(.{});
    defer app.deinit();
    var whole: Whole = .{};
    const user = z.testing.user(Whole, try app.open(&whole, .{}));
    try app.background(&whole, Whole.nothing, .{}, Whole.more);
    try app.backgroundLatest(&whole, .nothing, Whole.nothing, .{}, Whole.more);
    for (0..200) |_| {
        if (whole.count == 2) break;
        try t.io.sleep(.fromMilliseconds(5), .awake);
        try user.wait(1);
    }
    try t.expectEqual(2, whole.count);
}

/// Draws by hand, and counts what is asked of it.
const Steady = struct {
    const UI = z.UI(Steady);
    pub const Key = enum { pad, nothing, draw };

    updates: u32 = 0,
    views: u32 = 0,
    read: u32 = 0,
    moved: u32 = 0,
    version: ?u64 = null,
    dot: f32 = 10,
    seen: *Seen,

    const Seen = struct { views: u32 = 0, paints: u32 = 0 };
    const Dot = struct { x: f32, seen: *Seen };

    pub fn onUpdate(self: *Steady) void {
        self.updates += 1;
    }

    pub fn view(self: *const Steady, ui: *UI) UI.Node {
        self.seen.views += 1;
        return ui.col(.{ .children = &.{
            ui.canvas(.{
                .key = .pad,
                .alt = "A dot",
                .style = z.style.wPx(100).hPx(50),
                .version = self.version,
                .data = Dot{ .x = self.dot, .seen = self.seen },
                .paint = paint,
                .pointer = UI.Pointer{ .onMove = move },
            }),
            ui.button(.{ .key = .nothing, .label = "Nothing", .onClick = nothing }),
            ui.button(.{ .key = .draw, .label = "Draw", .onClick = draw }),
        } });
    }

    fn paint(canvas: *z.Canvas, dot: Dot) void {
        dot.seen.paints += 1;
        canvas.circle(.{
            .center = .init(dot.x, 20),
            .radius = 5,
            .fill = .solid(canvas.themed(.primary)),
        });
    }

    fn move(self: *Steady, _: z.PointerInfo) void {
        self.moved += 1;
    }
    fn nothing(_: *Steady) void {}
    fn draw(self: *Steady) void {
        self.dot += 10;
        if (self.version) |*version| version.* += 1;
    }
    fn more(self: *Steady) void {
        self.read += 1;
    }
};

test "design: what changes nothing draws nothing" {
    var app = headless(.{});
    defer app.deinit();
    var seen: Steady.Seen = .{};
    var steady: Steady = .{ .seen = &seen };
    const window = try app.open(&steady, .{});
    const user = z.testing.user(Steady, window);

    // A button is there at once: only a change of it is a transition.
    try user.wait(1);
    const opened = window.stats().frames;
    for (0..20) |_| try user.wait(16);
    try t.expectEqual(opened, window.stats().frames);

    // Timers start, go off and stop, and the view runs each time.
    try user.hover(.pad);
    const before = window.stats();
    try t.expect(before.frames > 0);
    app.after(&steady, .soon, 50, Steady.nothing);
    app.every(&steady, .often, 20, Steady.nothing);
    try user.wait(100);
    app.cancel(&steady, .often);
    try user.wait(20);
    const moved = steady.moved;
    try user.harness().moveTo(.init(30, 30));
    try user.harness().moveTo(.init(40, 30));
    try t.expectEqual(moved + 2, steady.moved);
    app.refresh();
    try user.wait(1);
    const after = window.stats();
    try t.expect(after.views > before.views + 5);
    try t.expectEqual(before.frames, after.frames);

    // Without a version the canvas is asked, and what it draws is shown.
    steady.dot = 60;
    window.refresh();
    try user.wait(1);
    try t.expectEqual(after.frames + 1, window.stats().frames);
}

test "design: a canvas with a version paints when that is another" {
    var app = headless(.{ .theme = &z.light });
    defer app.deinit();
    var seen: Steady.Seen = .{};
    var steady: Steady = .{ .seen = &seen, .version = 1 };
    const window = try app.open(&steady, .{});
    const user = z.testing.user(Steady, window);
    const first = seen.paints;
    try user.hover(.pad);
    app.refresh();
    try user.wait(50);
    try t.expectEqual(first, seen.paints);

    try user.click(.draw);
    try t.expectEqual(first + 1, seen.paints);
    try t.expectEqual(seen.paints, window.stats().canvas_paints);

    // Its colours are those of the theme.
    const frames = window.stats().frames;
    app.setTheme(&z.dark);
    try user.wait(1);
    try t.expect(seen.paints > first + 1);
    try t.expect(window.stats().frames > frames);

    // What it keeps goes with it: many builds sweep the data of old ones.
    for (0..300) |_| {
        app.refresh();
        try user.wait(1);
    }
    const settled = seen.paints;
    try user.click(.draw);
    try t.expectEqual(settled + 1, seen.paints);
}

test "design: one window is shown anew, and the app gets ready before" {
    var app = headless(.{});
    defer app.deinit();
    var seen: [2]Steady.Seen = .{ .{}, .{} };
    var one: Steady = .{ .seen = &seen[0] };
    var two: Steady = .{ .seen = &seen[1] };
    const first = try app.open(&one, .{});
    const user_one = z.testing.user(Steady, first);
    const user_two = z.testing.user(Steady, try app.open(&two, .{}));
    try user_one.wait(1);
    try user_two.wait(1);

    const views = .{ seen[0].views, seen[1].views };
    first.refresh();
    try user_one.wait(1);
    try user_two.wait(1);
    try t.expectEqual(views[0] + 1, seen[0].views);
    try t.expectEqual(views[1], seen[1].views);
    app.refresh();
    try user_one.wait(1);
    try user_two.wait(1);
    try t.expectEqual(views[1] + 1, seen[1].views);
    try t.expectEqual(one.updates, seen[0].views);
    try t.expectEqual(two.updates, seen[1].views);
}

/// Its data comes in at any time and is worked on once for each picture.
const Feed = struct {
    const UI = z.UI(Feed);
    pub const Key = enum { level };

    window: ?*z.Window = null,
    /// What came in and waits.
    waiting: u32 = 0,
    level: u32 = 0,
    version: u64 = 0,
    frames: u32 = 0,
    updates: u32 = 0,
    drawn: *u32,
    fails: bool = false,
    errors: u32 = 0,
    /// Whether only the view shows it, and no picture.
    view_only: bool = false,
    /// Whether the text of the view follows the level.
    tells: bool = false,

    const Level = struct { level: u32, drawn: *u32 };
    const picture = 9;

    pub fn onOpen(self: *Feed, window: *z.Window) !void {
        self.window = window;
        const black: [4 * 4 * 4]u8 = @splat(0);
        try window.setTexture(picture, 4, 4, &black);
    }

    pub fn onUpdate(self: *Feed) void {
        self.updates += 1;
    }

    pub fn onFrame(self: *Feed) !void {
        self.frames += 1;
        if (self.fails) return error.Broken;
        if (self.waiting == 0) return;
        self.level += self.waiting;
        self.waiting = 0;
        const window = self.window.?;
        if (self.view_only) return window.refresh();
        self.version += 1;
        const row: [4 * 4]u8 = @splat(@truncate(self.level));
        try window.updateTexture(picture, .{
            .x = 0,
            .y = 1,
            .width = 4,
            .height = 1,
            .pixels = &row,
        });
        window.refresh();
    }

    pub fn onError(self: *Feed, _: anyerror) void {
        self.errors += 1;
    }

    fn take(self: *Feed, amount: u32) void {
        self.waiting += amount;
        self.window.?.refresh();
    }

    pub fn view(self: *const Feed, ui: *UI) UI.Node {
        return ui.col(.{ .children = &.{
            ui.text(.{ .key = .level, .value = if (self.tells) ui.fmt("{d}", .{self.level}) else "" }),
            ui.canvas(.{
                .alt = "The level",
                .style = z.style.wPx(100).hPx(50),
                .version = self.version,
                .data = Level{ .level = self.level, .drawn = self.drawn },
                .paint = paint,
            }),
        } });
    }

    fn paint(canvas: *z.Canvas, data: Level) void {
        data.drawn.* = data.level;
        canvas.circle(.{
            .center = .init(@floatFromInt(data.level), 20),
            .radius = 5,
            .fill = .solid(canvas.themed(.primary)),
        });
    }
};

test "design: an app works once for a picture, and it is in that picture" {
    var app = headless(.{});
    defer app.deinit();
    var drawn: u32 = 0;
    var feed: Feed = .{ .drawn = &drawn };
    const window = try app.open(&feed, .{});
    const user = z.testing.user(Feed, window);
    const rt = user.harness().rt;
    try user.wait(1);
    try user.wait(1);
    const before = window.stats();
    const frames = feed.frames;
    const updates = feed.updates;

    // The loop goes round for each event while the screen is not ready.
    for (1..5) |i| {
        feed.take(@intCast(i));
        try rt.pump(.fromNs(user.harness().now_ns));
    }
    try t.expectEqual(updates + 4, feed.updates);
    try t.expectEqual(frames, feed.frames);
    try t.expect(rt.frameHookDue());

    // Its picture, its canvas and its view are all of the same moment.
    feed.tells = true;
    try user.wait(1);
    const after = window.stats();
    try t.expectEqual(frames + 1, feed.frames);
    try t.expectEqual(before.frames + 1, after.frames);
    try t.expectEqual(before.texture_bytes + 4 * 4, after.texture_bytes);
    try t.expectEqual(10, drawn);
    try t.expectEqualStrings("10", try user.textOf(.level));

    // Nothing more comes of it, and nothing asks it again.
    for (0..5) |_| try user.wait(16);
    try t.expectEqual(frames + 1, feed.frames);
    try t.expectEqual(after.frames, window.stats().frames);

    // It is asked after an event with nothing for it, and no picture is made.
    const now = user.harness().now_ns;
    window.refresh();
    try rt.pump(.fromNs(now));
    try rt.announceFrame(.fromNs(now));
    try t.expectEqual(frames + 2, feed.frames);
    try t.expect(!rt.wantsFrame() and !rt.frameHookDue());

    // With something for it there is one, and its own refresh asks nothing.
    feed.take(1);
    try rt.pump(.fromNs(now));
    try t.expect(!rt.wantsFrame());
    try rt.announceFrame(.fromNs(now));
    try t.expectEqual(frames + 3, feed.frames);
    try t.expect(rt.wantsFrame() and !rt.frameHookDue());
    try user.wait(1);

    // A refresh in it is enough for a picture, with nothing else new.
    feed.view_only = true;
    feed.take(1);
    try rt.pump(.fromNs(now));
    try t.expect(!rt.wantsFrame());
    try rt.announceFrame(.fromNs(now));
    try t.expect(rt.wantsFrame() and !rt.frameHookDue());
    try user.wait(1);
    try t.expectEqualStrings("12", try user.textOf(.level));

    feed.fails = true;
    window.refresh();
    try user.wait(1);
    try t.expectEqual(1, feed.errors);
}

test "design: part of a picture is changed" {
    var app = headless(.{});
    defer app.deinit();
    var seen: Steady.Seen = .{};
    var steady: Steady = .{ .seen = &seen };
    const window = try app.open(&steady, .{});
    const user = z.testing.user(Steady, window);
    const clear: [4 * 3 * 4]u8 = @splat(0);
    const white: [2 * 1 * 4]u8 = @splat(255);

    // Both in one frame, and then another.
    try window.setTexture(7, 4, 3, &clear);
    try window.updateTexture(7, .{ .x = 1, .y = 2, .width = 2, .height = 1, .pixels = &white });
    try user.wait(1);
    const sent = window.stats();
    try t.expectEqual(clear.len, sent.texture_bytes);
    const pixels = user.harness().rt.owned_textures.get(7).?.pixels;
    try t.expectEqualSlices(u8, &white, pixels[(2 * 4 + 1) * 4 ..][0..white.len]);
    try t.expectEqual(0, pixels[(2 * 4) * 4]);
    try t.expectEqual(0, pixels[(2 * 4 + 3) * 4]);

    try window.updateTexture(7, .{ .x = 0, .y = 0, .width = 2, .height = 1, .pixels = &white });
    try user.wait(1);
    const again = window.stats();
    // The patch alone goes, and it is shown although nothing else is new.
    try t.expectEqual(sent.texture_bytes + white.len, again.texture_bytes);
    try t.expectEqual(sent.frames + 1, again.frames);

    // Two edits in different columns and rows share one bounding box.
    const red = [_]u8{ 255, 0, 0, 255 };
    const blue = [_]u8{ 0, 0, 255, 255 };
    try window.updateTexture(7, .{
        .x = 2,
        .y = 2,
        .width = 1,
        .height = 1,
        .pixels = &red,
    });
    try window.updateTexture(7, .{
        .x = 1,
        .y = 1,
        .width = 1,
        .height = 1,
        .pixels = &blue,
    });
    try user.wait(1);
    const merged = window.stats();
    try t.expectEqual(again.texture_bytes + 2 * 2 * 4, merged.texture_bytes);
    try t.expectEqual(again.frames + 1, merged.frames);
    try t.expectEqualSlices(u8, &blue, pixels[20..24]);
    try t.expectEqualSlices(u8, &red, pixels[40..44]);
    try t.expectEqualSlices(u8, white[0..4], pixels[36..40]);

    const wrong: z.TexturePart = .{ .x = 0, .y = 0, .width = 2, .height = 2, .pixels = &white };
    try t.expectError(error.InvalidExtent, window.updateTexture(7, wrong));
    // Outside of the picture, or of none: only logged.
    const outside: z.TexturePart = .{ .x = 3, .y = 0, .width = 2, .height = 1, .pixels = &white };
    try window.updateTexture(7, outside);
    try window.updateTexture(8, outside);
    try user.wait(1);
}

test "design: an upload that failed goes with the next frame" {
    var app = headless(.{});
    defer app.deinit();
    var seen: Steady.Seen = .{};
    var steady: Steady = .{ .seen = &seen };
    const window = try app.open(&steady, .{});
    const user = z.testing.user(Steady, window);
    const rt = user.harness().rt;
    try user.wait(500);
    try t.expect(!rt.wantsFrame());

    // A large picture needs a buffer, and the device has none left.
    const pixels = try t.allocator.alloc(u8, 512 * 512 * 4);
    defer t.allocator.free(pixels);
    @memset(pixels, 7);
    try window.setTexture(7, 512, 512, pixels);
    var taken: std.ArrayList(@TypeOf(rt.uploads.buffer)) = .empty;
    defer taken.deinit(t.allocator);
    const Quiet = struct {
        fn say(_: gpu.Diagnostic) void {}
    };
    rt.dev.context.options.diagnostics = Quiet.say;
    const small: gpu.BufferDesc = .{ .size = 16, .usage = .{ .vertex = true, .writes = .transient } };
    while (rt.dev.createBuffer(small)) |buffer| {
        try taken.append(t.allocator, buffer);
    } else |_| {}
    const before = window.stats().texture_bytes;
    try t.expect(taken.items.len > 10);
    try user.wait(1);
    try t.expectEqual(before, window.stats().texture_bytes);
    try t.expect(rt.wantsFrame());

    for (taken.items) |buffer| rt.dev.destroy(buffer);
    try user.wait(1);
    try t.expectEqual(before + pixels.len, window.stats().texture_bytes);
    try t.expect(!rt.wantsFrame());
}

test "design: an app hears that there is something to read" {
    var app = headless(.{});
    defer app.deinit();
    var seen: [2]Steady.Seen = .{ .{}, .{} };
    var one: Steady = .{ .seen = &seen[0] };
    var two: Steady = .{ .seen = &seen[1] };
    const user = z.testing.user(Steady, try app.open(&one, .{}));
    const other = z.testing.user(Steady, try app.open(&two, .{}));
    try app.watch(&one, .pipe, 40, Steady.more);
    try app.watch(&one, .again, 40, Steady.more);
    try app.watch(&one, .again, 41, Steady.more);
    try app.watch(&two, .pipe, 40, Steady.more);

    try user.readable(40);
    try other.readable(40);
    try t.expectEqual(1, one.read);
    try t.expectEqual(1, two.read);
    app.unwatch(&one, .pipe);
    try user.readable(40);
    try t.expectEqual(1, one.read);
    try user.readable(41);
    try t.expectEqual(2, one.read);

    user.window.close();
    try t.expectEqual(1, app.watches.items.len);
    try other.readable(40);
    try t.expectEqual(2, two.read);
}

/// A part that knows nothing of the app it is in: it gets what it shows, and
/// says what happened through a function of its owner.
const Stars = struct {
    const UI = z.UI(Stars);
    pub const Key = union(enum) { star: u8 };

    given: u8 = 0,
    owner: *anyopaque,
    onRate: *const fn (*anyopaque, u8) void,

    pub fn view(self: *const Stars, ui: *UI) UI.Node {
        var row = ui.beginRow(.{});
        for (1..6) |n| {
            const star: u8 = @intCast(n);
            row.append(ui.button(.{
                .key = .{ .star = star },
                .label = if (star <= self.given) "Full" else "Empty",
                .onClick = ui.bind(rate, star),
            }));
        }
        return row.end();
    }

    fn rate(self: *Stars, star: u8) void {
        self.given = star;
        self.onRate(self.owner, star);
    }
};

fn Rated(comptime name: []const u8) type {
    return struct {
        const Self = @This();
        const UI = z.UI(Self);
        pub const title = name;
        pub const Key = enum { total, drop };
        const Wide = struct { a: u64, b: u64, c: *const u8, d: u64 };

        stars: ?Stars = null,
        total: u32 = 0,
        mark: u8 = 7,

        pub fn view(self: *const Self, ui: *UI) UI.Node {
            return ui.col(.{
                .children = &.{
                    ui.number(.{ .key = .total, .value = self.total }),
                    if (self.stars) |*stars| ui.component(stars) else .empty,
                    ui.button(.{
                        .key = .drop,
                        .label = "Drop",
                        // All of the 32 bytes there are for bound values.
                        .onClick = ui.bind(drop, Wide{ .a = 1, .b = 2, .c = &self.mark, .d = 3 }),
                    }),
                },
            });
        }

        fn rated(raw: *anyopaque, star: u8) void {
            const self: *Self = @ptrCast(@alignCast(raw));
            self.total += star;
        }

        fn drop(self: *Self, wide: Wide) void {
            std.debug.assert(wide.a == 1 and wide.b == 2 and wide.c.* == 7 and wide.d == 3);
            self.stars = null;
        }
    };
}

test "design: a component of its own works in any app, and goes with its handlers" {
    inline for (.{ Rated("one"), Rated("two") }) |App| {
        var app = headless(.{});
        defer app.deinit();
        var rated: App = .{};
        rated.stars = .{ .owner = &rated, .onRate = App.rated };
        const window = try app.open(&rated, .{});
        const user = z.testing.user(App, window);
        const inside = z.testing.user(Stars, window);

        // What is bound is made anew with every build.
        for (0..40) |_| {
            try inside.click(.{ .star = 2 });
            try inside.click(.{ .star = 5 });
        }
        try t.expectEqual(40 * 7, rated.total);
        try t.expectEqual(5, rated.stars.?.given);

        // It goes while a press on it is under way.
        const star = try inside.rectOf(.{ .star = 3 });
        try user.harness().moveTo(.init(star.origin.x + 2, star.origin.y + 2));
        try user.harness().press(0, .{});
        rated.stars = null;
        app.refresh();
        try user.wait(1);
        try user.harness().release(0, .{});
        try user.wait(1);
        try t.expectEqual(40 * 7, rated.total);
        try user.click(.drop);
        try t.expect(!try inside.isShown(.{ .star = 3 }));
    }
}

test "design: removing an earlier watch cannot deliver the same readiness twice" {
    const Reader = struct {
        app: *z.Application,
        calls: usize = 0,

        pub fn view(_: *const @This(), ui: *z.UI(@This())) z.UI(@This()).Node {
            return ui.text(.{ .value = "Listening" });
        }

        fn cancelEarlier(self: *@This()) void {
            self.calls += 1;
            self.app.unwatch(self, .earlier);
        }
        fn earlier(_: *@This()) void {
            unreachable;
        }

        fn replace(self: *@This()) void {
            self.app.unwatch(self, .replacement);
            self.app.unwatch(self, .replace);
            self.app.watch(self, .replacement, 40, cancelEarlier) catch unreachable;
        }
    };
    var app = headless(.{});
    defer app.deinit();
    var reader = Reader{ .app = &app };
    const user = z.testing.user(Reader, try app.open(&reader, .{}));
    try app.watch(&reader, .earlier, 40, Reader.earlier);
    try app.watch(&reader, .later, 40, Reader.cancelEarlier);
    try user.readable(40);
    try t.expectEqual(1, reader.calls);
    try user.readable(40);
    try t.expectEqual(2, reader.calls);

    // Replacing both watches must not reuse this readiness notification.
    app.unwatch(&reader, .later);
    try app.watch(&reader, .replacement, 40, Reader.earlier);
    try app.watch(&reader, .replace, 40, Reader.replace);
    try user.readable(40);
    try t.expectEqual(2, reader.calls);
    try user.readable(40);
    try t.expectEqual(3, reader.calls);
}

/// Two parts hear of the same file descriptor, and each stops the other or
/// starts itself again.
const Pair = struct {
    const UI = z.UI(Pair);

    app: *z.Application,
    reads: [2]u32 = .{ 0, 0 },
    again: u32 = 0,

    pub fn view(_: *const Pair, ui: *UI) UI.Node {
        return ui.text(.{ .value = "Pair" });
    }
    fn first(self: *Pair) void {
        self.reads[0] += 1;
        self.app.unwatch(self, .second);
    }
    fn second(self: *Pair) void {
        self.reads[1] += 1;
        self.app.unwatch(self, .first);
    }
    fn restart(self: *Pair) void {
        self.again += 1;
        self.app.watch(self, .again, 51, restart) catch unreachable;
    }
};

test "design: what reads may stop another, or start anew" {
    var app = headless(.{});
    defer app.deinit();
    var pair: Pair = .{ .app = &app };
    const user = z.testing.user(Pair, try app.open(&pair, .{}));
    try app.watch(&pair, .first, 50, Pair.first);
    try app.watch(&pair, .second, 50, Pair.second);
    try app.watch(&pair, .again, 51, Pair.restart);
    try user.readable(50);
    try t.expectEqual(1, pair.reads[0] + pair.reads[1]);
    try user.readable(51);
    try t.expectEqual(1, pair.again);
    try user.readable(51);
    try t.expectEqual(2, pair.again);
}

/// Rows and cells are made later than the view, in memory of their own.
const Dots = struct {
    const UI = z.UI(Dots);
    const square =
        \\<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 8 8"><rect width="8" height="8" fill="#f00"/></svg>
    ;

    kind: enum { list, table } = .list,
    count: usize = 3,
    version: ?u64 = 1,
    paints: u32 = 0,

    pub fn view(self: *const Dots, ui: *UI) UI.Node {
        return switch (self.kind) {
            .list => ui.list(.{
                .label = "Dots",
                .count = self.count,
                .row_height = 30,
                .row = one,
                .style = s.fill(),
            }),
            .table => ui.table(.{
                .columns = &.{.{ .title = "Dot" }},
                .count = self.count,
                .cell = cell,
                .style = s.fill(),
            }),
        };
    }

    fn cell(self: *const Dots, ui: *UI, index: usize, _: usize) UI.Node {
        return self.one(ui, index);
    }

    fn one(self: *const Dots, ui: *UI, _: usize) UI.Node {
        return ui.row(.{ .children = &.{
            ui.canvas(.{
                .alt = "",
                .style = s.size(4),
                .version = self.version,
                .data = @constCast(self),
                .paint = paint,
            }),
            ui.image(.{ .alt = "", .src = .embed(square), .style = s.size(4) }),
        } });
    }

    fn paint(canvas: *z.Canvas, self: *Dots) void {
        self.paints += 1;
        canvas.circle(.{
            .center = .init(8, 8),
            .radius = 4,
            .fill = .solid(canvas.themed(.text)),
        });
    }
};

test "design: rows and cells have canvases and pictures" {
    for ([_]@FieldType(Dots, "kind"){ .list, .table }) |kind| {
        var app = headless(.{ .theme = &z.light });
        defer app.deinit();
        var dots: Dots = .{ .kind = kind };
        const window = try app.open(&dots, .{});
        const user = z.testing.user(Dots, window);
        try user.wait(16);
        const rt = user.harness().rt;
        try t.expectEqual(3, rt.canvases.count());
        try t.expectEqual(3, rt.image_bindings.count());
        const light = dots.paints;
        try t.expect(light >= 3);

        // They stay when the window is built again, and are not painted anew.
        app.refresh();
        try user.wait(16);
        try t.expectEqual(3, rt.image_bindings.count());
        try t.expectEqual(light, dots.paints);

        // Another theme has other colours.
        app.setTheme(&z.dark);
        try user.wait(16);
        try t.expectEqual(light + 3, dots.paints);

        // A row that goes takes its own with it.
        dots.count = 2;
        app.refresh();
        try user.wait(16);
        try user.wait(16);
        try t.expectEqual(2, rt.canvases.count());
        try t.expectEqual(2, rt.image_bindings.count());

        // Without a version the data of each build is another, and what the
        // rows use is never freed under them.
        dots.version = null;
        for (0..300) |_| {
            app.refresh();
            try user.wait(1);
        }
        try t.expect(dots.paints > 300);
        window.close();
    }
}

/// Rows read words the app keeps, and a handler may change them in place.
const Names = struct {
    const UI = z.UI(Names);
    pub const Key = union(enum) { all, row: usize, title, name, same };

    names: [40][]const u8 = @splat("Old"),
    title: []const u8 = "Title",
    name: z.TextBuffer(16) = .{},

    pub fn view(self: *const Names, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().gap(1), .children = &.{
            ui.text(.{ .key = .title, .value = self.title }),
            ui.input(.{ .key = .name, .label = "Name", .value = self.name.text(), .onChange = rename }),
            ui.button(.{ .key = .same, .label = "Same", .onClick = same }),
            ui.list(.{
                .key = .all,
                .label = "Names",
                .count = self.names.len,
                .row_height = 24,
                .row = one,
                .style = s.grow(),
            }),
        } });
    }

    fn one(self: *const Names, ui: *UI, index: usize) UI.Node {
        return ui.text(.{ .key = .{ .row = index }, .value = self.names[index] });
    }

    fn rename(self: *Names, text: []const u8) void {
        self.name.set(text);
    }
    fn same(_: *Names) void {}
};

test "design: a view that returns what it did still shows what its rows and fields changed" {
    var app = headless(.{});
    defer app.deinit();
    var names: Names = .{};
    const window = try app.open(&names, .{ .height = 400 });
    const user = z.testing.user(Names, window);
    try t.expectEqualStrings("Old", try user.textOf(.{ .row = 2 }));

    // Nothing the view returns changes, but a row reads new words.
    names.names[2] = "New";
    app.refresh();
    try user.wait(1);
    try t.expectEqualStrings("New", try user.textOf(.{ .row = 2 }));
    try t.expectEqualStrings("Old", try user.textOf(.{ .row = 3 }));

    // What was typed stays through handlers that change nothing.
    try user.click(.name);
    try user.write("Ada");
    try user.click(.same);
    app.refresh();
    try user.wait(1);
    try t.expectEqualStrings("Ada", names.name.text());
    try t.expectEqualStrings("Ada", try user.textOf(.name));
    try user.click(.name);
    try user.write("!");
    try t.expectEqualStrings("Ada!", names.name.text());

    // Words of the view itself change too, and the rows stay as they are.
    names.title = "Other";
    app.refresh();
    try user.wait(1);
    try t.expectEqualStrings("Other", try user.textOf(.title));
    try t.expectEqualStrings("New", try user.textOf(.{ .row = 2 }));
}

test "the parts from other files are methods that compile, with the types of `Handler` and `Key`" {
    const App = struct {
        const Self = @This();
        pub const Key = enum { save };

        pub fn view(_: *const Self, ui: *z.UI(Self)) z.UI(Self).Node {
            return ui.spacer();
        }
    };
    const UI = z.UI(App);
    // Functions are compiled when they are used: one that only hands its
    // parameters on could be wrong for as long as nobody calls it.
    inline for (.{ UI, z.Window }) |T| {
        inline for (comptime std.meta.declarations(T)) |name| {
            const Decl = @TypeOf(@field(T, name));
            if (@typeInfo(Decl) != .@"fn" or @typeInfo(Decl).@"fn".is_generic) continue;
            std.mem.doNotOptimizeAway(&@field(T, name));
        }
    }
    // Spelled out where they are used, so that editors can show them.
    try std.testing.expect(UI.Click == UI.Handler(void));
    try std.testing.expect(@FieldType(UI.IconButtonOptions, "onClick") == ?UI.Handler(void));
    try std.testing.expect(@FieldType(UI.SearchOptions, "onChange") == ?UI.Handler([]const u8));
    try std.testing.expect(@FieldType(UI.IconButtonOptions, "key") == ?UI.Key);
    try std.testing.expect(UI.Key == App.Key);
}
