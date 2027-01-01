//! Every widget on one page (`zig build run-widgets`): the quickest way to see
//! what there is, and what a theme does to it. Each card is a component in a
//! file of its own.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

const Choosing = @import("choosing.zig").Choosing;
const Fields = @import("fields.zig").Fields;
const Structure = @import("structure.zig").Structure;
const Pieces = @import("pieces.zig").Pieces;
const Places = @import("places.zig").Places;
const More = @import("more.zig").More;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{
        .app_id = "zer0-widgets",
        .theme = &z.dark,
    });
    defer app.deinit();

    var page: Page = .{ .app = &app };
    _ = try app.open(&page, .{ .title = "Widgets", .width = 1180, .height = 820 });
    try app.run();
}

const Page = struct {
    const UI = z.UI(Page);

    app: *z.Application,
    window: ?*z.Window = null,
    status: []const u8 = "Ready",
    wraps: bool = true,
    minimap: bool = false,
    choosing: Choosing = .{},
    fields: Fields = .{},
    structure: Structure = .{},
    pieces: Pieces = .{},
    places: Places = .{},
    more: More = .{},

    pub fn onOpen(self: *Page, window: *z.Window) !void {
        self.window = window;
        self.pieces.window = window;
        try self.more.fill(window.app.gpa);
    }

    pub fn onClose(self: *Page) void {
        self.more.deinit();
    }

    pub fn view(self: *const Page, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill(), .children = &.{
            self.top(ui),
            ui.divider(.horizontal),
            ui.scroll(.{ .style = s.grow().p(4), .children = &.{
                ui.row(.{ .style = s.wFull().gap(4).wrap().items(.start), .children = &.{
                    ui.component(&self.choosing),
                    ui.component(&self.fields),
                    ui.component(&self.structure),
                    ui.component(&self.pieces),
                    ui.component(&self.places),
                    ui.component(&self.more),
                } }),
            } }),
        } });
    }

    fn top(self: *const Page, ui: *UI) UI.Node {
        return ui.row(.{
            .style = s.px(3).py(1.5).gap(2).items(.center).rigid().bg(.surface),
            .children = &.{
                self.menus(ui),
                ui.spacer(),
                ui.text(.{ .value = self.status, .style = s.text(.sm).fg(.muted) }),
                ui.button(.{
                    .label = if (self.isDark()) "Light" else "Dark",
                    .variant = .ghost,
                    .size = .sm,
                    .tip = "Switch between the light and the dark theme",
                    .onClick = toggleTheme,
                }),
            },
        });
    }

    fn menus(self: *const Page, ui: *UI) UI.Node {
        return ui.menuBar(.{ .label = "Main menu", .menus = &.{
            .{ .label = "File", .items = &.{
                .{
                    .label = "New",
                    .icon = .plus,
                    .shortcut = "Ctrl+N",
                    .onClick = ui.bind(say, "New file"),
                },
                .{ .label = "Open recent", .items = &.{
                    .heading("This week"),
                    .{ .label = "README.md", .onClick = ui.bind(say, "README.md") },
                    .{ .label = "build.zig", .onClick = ui.bind(say, "build.zig") },
                } },
                .{
                    .label = "Save",
                    .shortcut = "Ctrl+S",
                    .onClick = ui.bind(say, "Saved"),
                },
                .divider,
                .{ .label = "Close", .danger = true, .onClick = close },
            } },
            .{ .label = "Edit", .items = &.{
                .{ .label = "Copy", .icon = .copy, .onClick = ui.bind(say, "Copied") },
                .{ .label = "Paste", .onClick = ui.bind(say, "Pasted") },
                .{ .label = "Undo", .enabled = false },
            } },
            .{ .label = "View", .items = &.{
                .heading("Editor"),
                .{
                    .label = "Word wrap",
                    .checked = self.wraps,
                    .keep_open = true,
                    .onClick = toggleWrap,
                },
                .{
                    .label = "Minimap",
                    .checked = self.minimap,
                    .keep_open = true,
                    .onClick = toggleMinimap,
                },
            } },
        } });
    }

    fn isDark(self: *const Page) bool {
        return self.app.theme == &z.dark;
    }

    fn toggleTheme(self: *Page) void {
        self.app.setTheme(if (self.isDark()) &z.light else &z.dark);
    }

    fn say(self: *Page, words: []const u8) void {
        self.status = words;
    }

    fn toggleWrap(self: *Page) void {
        self.wraps = !self.wraps;
    }

    fn toggleMinimap(self: *Page) void {
        self.minimap = !self.minimap;
    }

    fn close(self: *Page) void {
        self.window.?.close();
    }
};
