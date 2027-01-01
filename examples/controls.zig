//! Controls, colours and a long list in three tabs, light or dark
//! (`zig build run-controls`). `zig build dev-controls` reloads it whenever
//! this file is saved.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-controls" });
    defer app.deinit();

    var controls: Controls = .{ .app = &app };
    _ = try app.open(&controls, .{ .title = "Controls", .width = 900, .height = 640 });
    try app.run();
}

const panel = s.p(4).gap(3).rounded(.xl).border(.border).bg(.surface);

const Controls = struct {
    pub const Key = enum { rows };
    const UI = z.UI(Controls);
    const Permission = enum { off, some, all };

    app: *z.Application,
    window: ?*z.Window = null,
    tab: usize = 0,
    snapshots: bool = true,
    permission: Permission = .some,
    density: usize = 1,
    volume: f32 = 65,
    notes: z.TextBuffer(1024) = .init(""),
    hovered: bool = false,
    clicks: u32 = 0,
    right_clicks: u32 = 0,
    picked: usize = 0,

    pub fn onOpen(self: *Controls, window: *z.Window) void {
        self.window = window;
    }

    fn isDark(self: *const Controls) bool {
        return self.app.theme == &z.dark;
    }

    pub fn view(self: *const Controls, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().p(4.5).gap(3.5),
            .shortcuts = &.{.{ .key = .key_t, .ctrl = true, .onPress = toggleTheme }},
            .children = &.{
                self.header(ui),
                ui.tabs(.{
                    .label = "Parts",
                    .tabs = &.{ "Controls and text", "Colour and canvas", "A long list" },
                    .selected = self.tab,
                    .onChange = setTab,
                    .content = switch (self.tab) {
                        0 => self.controlsTab(ui),
                        1 => colorTab(ui),
                        else => listTab(ui),
                    },
                    .style = s.grow(),
                }),
            },
        });
    }

    fn header(self: *const Controls, ui: *UI) UI.Node {
        return ui.row(.{ .style = s.gap(2.5).items(.center), .children = &.{
            title(ui, "Controls"),
            ui.badge(.{ .label = "zer0", .tone = .primary }),
            ui.spacer(),
            ui.toggle(.{
                .label = "Dark (Ctrl+T)",
                .on = self.isDark(),
                .onClick = toggleTheme,
            }),
        } });
    }

    fn title(ui: *UI, words: []const u8) UI.Node {
        return ui.text(.{
            .value = words,
            .heading = 2,
            .style = s.text(.lg).font(.semibold),
        });
    }

    // ---- controls and text ----

    fn controlsTab(self: *const Controls, ui: *UI) UI.Node {
        return ui.row(.{ .style = s.grow().gap(3.5), .children = &.{
            self.switches(ui),
            self.texts(ui),
        } });
    }

    fn switches(self: *const Controls, ui: *UI) UI.Node {
        var badges = ui.beginRow(.{ .style = s.gap(2).wrap() });
        for (std.enums.values(z.BadgeTone)) |tone| {
            badges.append(ui.badge(.{ .label = @tagName(tone), .tone = tone }));
        }
        return ui.col(.{ .style = panel.grow(), .children = &.{
            title(ui, "Switches"),
            ui.checkbox(.{
                .label = "Automatic snapshots",
                .on = self.snapshots,
                .onClick = toggleSnapshots,
            }),
            ui.checkbox(.{
                .label = switch (self.permission) {
                    .off => "No permissions",
                    .some => "Some permissions",
                    .all => "All permissions",
                },
                .on = self.permission == .all,
                .partly = self.permission == .some,
                .onClick = nextPermission,
            }),
            ui.checkbox(.{
                .label = "Cannot be changed",
                .on = true,
                .enabled = false,
                .onClick = toggleSnapshots,
            }),
            ui.divider(.horizontal),
            ui.radioGroup(.{
                .label = "Density",
                .options = &.{ "Compact", "Cosy", "Roomy" },
                .selected = self.density,
                .direction = .horizontal,
                .onChange = setDensity,
            }),
            ui.divider(.horizontal),
            ui.slider(.{
                .label = "Volume",
                .value = self.volume,
                .min = 0,
                .max = 100,
                .step = 5,
                .onChange = setVolume,
                .style = s.wFull(),
            }),
            ui.progress(.{
                .label = "Volume",
                .value = self.volume / 100,
                .style = s.wFull(),
            }),
            badges.end(),
        } });
    }

    fn texts(self: *const Controls, ui: *UI) UI.Node {
        return ui.col(.{ .style = panel.grow(), .children = &.{
            title(ui, "Text"),
            ui.text(.{
                .value = "A paragraph is as wide as its place allows, and goes " ++
                    "on below where that is not enough.",
                .style = s.wrap().fg(.muted),
            }),
            ui.text(.{
                .value = "One line that is too long for its place ends in dots " ++
                    "instead of pushing everything else aside.",
                .style = s.lines(1).italic().text(.sm),
            }),
            ui.richText(.{
                .selectable = true,
                .onLink = follow,
                .spans = &.{
                    .{ .text = "Words can be " },
                    .{ .text = "bold", .weight = .bold },
                    .{ .text = ", " },
                    .{ .text = "slanted", .italic = true },
                    .{ .text = ", " },
                    .{ .text = "struck", .strike = true },
                    .{ .text = ", " },
                    .{ .text = "larger", .size = 18 },
                    .{ .text = " or " },
                    .{ .text = "a link", .link = "https://ziglang.org/" },
                    .{ .text = ". Drag over them to select." },
                },
            }),
            ui.textArea(.{
                .label = "Notes",
                .value = self.notes.text(),
                .placeholder = "Several lines",
                .rows = 3,
                .onChange = setNotes,
                .style = s.wFull(),
            }),
            ui.button(.{
                .label = "A card to click",
                .variant = .bare,
                .onClick = click,
                .onRightClick = rightClick,
                .pointer = .{ .onEnter = enter, .onLeave = leave },
                .style = s.wFull().p(3.5).gap(1.5).items(.start).rounded(.lg)
                    .border(.border).bg(.background).hover(s.border(.primary)),
                .content = ui.col(.{ .style = s.gap(1), .children = &.{
                    ui.text(.{
                        .value = if (self.hovered)
                            "Now click, left or right"
                        else
                            "A card to click",
                        .style = s.font(.semibold),
                    }),
                    ui.text(.{
                        .value = ui.fmt("Left {d}, right {d}", .{
                            self.clicks, self.right_clicks,
                        }),
                        .style = s.text(.sm).fg(.muted),
                    }),
                } }),
            }),
        } });
    }

    // ---- colour and canvas ----

    fn colorTab(ui: *UI) UI.Node {
        return ui.col(.{ .style = s.grow().gap(3.5), .children = &.{
            ui.row(.{ .style = s.hPx(140).gap(3.5), .children = &.{
                ui.box(.{
                    .style = s.grow().hFull().p(3.5).justify(.end).items(.start)
                        .cornersPx(22, 8, 22, 8).gradient(.{
                        .from = .hex(0x2563eb),
                        .to = .hex(0xec4899),
                        .angle = 20,
                    }),
                    .children = &.{ui.text(.{
                        .value = "Frosted glass",
                        .style = s.px(3.5).py(2.5).rounded(.xl).glass(10).fg(.white)
                            .bg(z.ThemeColor.hex(0x0f172a).alpha(0.35)),
                    })},
                }),
                ui.box(.{
                    .style = s.wPx(220).hFull().p(3.5).justify(.end).rounded(.xl2)
                        .gradient(.{
                        .kind = .mesh,
                        .from = .hex(0x06b6d4),
                        .via = .hex(0xf97316),
                        .to = .hex(0x8b5cf6),
                        .last = .hex(0x10b981),
                    }),
                    .children = &.{ui.text(.{
                        .value = "Four corners",
                        .style = s.fg(.white),
                    })},
                }),
            } }),
            ui.canvas(.{
                .alt = "A week of numbers, rising",
                .data = samples,
                .paint = paintSamples,
                .style = s.wFull().hPx(120).rounded(.lg).bg(.surface),
            }),
            chips(ui),
        } });
    }

    const samples = [_]f32{
        0.22, 0.48, 0.35, 0.64, 0.58, 0.82, 0.71, 0.90, 0.66, 0.78, 0.88, 0.95,
    };

    fn paintSamples(canvas: *z.Canvas, values: [samples.len]f32) void {
        const pad = 12;
        const height = canvas.size.height - 2 * pad;
        const step = (canvas.size.width - 2 * pad) / samples.len;
        const color = canvas.themed(.primary);
        var before: ?z.Point = null;
        for (values, 0..) |value, i| {
            const x = pad + @as(f32, @floatFromInt(i)) * step;
            const y = pad + height * (1 - value);
            canvas.rect(.{
                .bounds = .init(x + 3, y, step - 6, height * value),
                .fill = .solid(color.withAlpha(0.3)),
                .radius = 4,
            });
            const at: z.Point = .init(x + step / 2, y);
            if (before) |from| canvas.line(.{
                .from = from,
                .to = at,
                .color = color,
                .width = 2.5,
            });
            before = at;
        }
    }

    fn chips(ui: *UI) UI.Node {
        const names = [_][]const u8{
            "Vulkan",         "Pure Zig",   "Flexbox", "Grid",
            "Long lists",     "Glass",      "Canvas",  "Light and dark",
            "Screen readers", "Hot reload", "SVG",     "Springs",
        };
        var row = ui.beginScroll(.{
            .scrolling = .{ .direction = .horizontal },
            .style = s.wFull().p(2).gap(2.5).rigid().rounded(.lg)
                .border(.border).bg(.surface),
        });
        for (names) |name| row.append(ui.text(.{
            .value = name,
            .style = s.px(3.5).py(1.5).rigid().rounded(.full).bg(.background),
        }));
        return row.end();
    }

    // ---- a long list ----

    const row_count = 300;
    const row_heights = blk: {
        var heights: [row_count]f32 = undefined;
        for (&heights, 0..) |*height, i| height.* = 34 + 14 * (i % 3);
        break :blk heights;
    };

    fn listTab(ui: *UI) UI.Node {
        return ui.col(.{ .style = s.grow().gap(2.5), .children = &.{
            ui.row(.{ .style = s.items(.center), .children = &.{
                ui.text(.{
                    .value = "300 rows of three heights",
                    .style = s.grow().text(.sm).fg(.muted),
                }),
                ui.button(.{ .label = "Go to row 240", .onClick = jump }),
            } }),
            ui.list(.{
                .key = .rows,
                .label = "Rows",
                .count = row_count,
                .row_height = 48,
                .heights = &row_heights,
                .row = listRow,
                .style = s.grow().p(1.5).rounded(.lg).border(.border).bg(.surface),
            }),
        } });
    }

    fn listRow(self: *const Controls, ui: *UI, index: usize) UI.Node {
        const height = row_heights[index];
        return ui.button(.{
            .label = ui.fmt("Row {d}, {d:.0} pixels high", .{ index + 1, height }),
            .variant = .ghost,
            .selected = index == self.picked,
            .onClick = ui.bind(pick, index),
            .style = s.wFull().hPx(height - 4).justify(.start),
        });
    }

    // ---- what can happen ----

    fn setTab(self: *Controls, tab: usize) void {
        self.tab = tab;
    }

    fn toggleTheme(self: *Controls) void {
        self.app.setTheme(if (self.isDark()) &z.light else &z.dark);
    }

    fn toggleSnapshots(self: *Controls) void {
        self.snapshots = !self.snapshots;
    }

    fn nextPermission(self: *Controls) void {
        self.permission = switch (self.permission) {
            .off => .some,
            .some => .all,
            .all => .off,
        };
    }

    fn setDensity(self: *Controls, density: usize) void {
        self.density = density;
    }

    fn setVolume(self: *Controls, volume: f32) void {
        self.volume = volume;
    }

    fn setNotes(self: *Controls, notes: []const u8) void {
        self.notes.set(notes);
    }

    fn follow(self: *Controls, link: []const u8) void {
        self.window.?.openUri(link);
    }

    fn enter(self: *Controls, _: z.PointerInfo) void {
        self.hovered = true;
    }

    fn leave(self: *Controls, _: z.PointerInfo) void {
        self.hovered = false;
    }

    fn click(self: *Controls) void {
        self.clicks += 1;
    }

    fn rightClick(self: *Controls) void {
        self.right_clicks += 1;
    }

    fn pick(self: *Controls, index: usize) void {
        self.picked = index;
    }

    fn jump(self: *Controls) void {
        self.picked = 239;
        self.window.?.scrollToRow(.rows, 239, .center);
    }
};
