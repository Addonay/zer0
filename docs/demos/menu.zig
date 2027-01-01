//! A menu with a check, a menu in a menu, and an item in red.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    wrap: bool = true,
    zoom: u32 = 100,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill(),
            .children = &.{
                ui.menuBar(.{
                    .label = "Main menu",
                    .style = s.p(1).bg(.surface),
                    .menus = &.{
                        .{ .label = "File", .items = &.{
                            .{ .label = "New", .icon = .plus, .shortcut = "Ctrl+N" },
                            .{ .label = "Save", .shortcut = "Ctrl+S", .enabled = false },
                            .divider,
                            .{ .label = "Quit", .danger = true },
                        } },
                        .{ .label = "View", .items = &.{
                            .{
                                .label = "Word wrap",
                                .checked = self.wrap,
                                .keep_open = true,
                                .onClick = flipWrap,
                            },
                            .{ .label = "Zoom", .items = &.{
                                self.level(ui, 50),
                                self.level(ui, 100),
                                self.level(ui, 150),
                                self.level(ui, 200),
                            } },
                        } },
                    },
                }),
                ui.col(.{ .style = s.grow().center(), .children = &.{
                    ui.text(.{
                        .value = ui.fmt("Wrap {s}, zoom {d}%", .{
                            if (self.wrap) "on" else "off",
                            self.zoom,
                        }),
                        .style = s.fg(.muted),
                    }),
                } }),
            },
        });
    }

    fn level(self: *const App, ui: *UI, percent: u32) UI.MenuItem {
        return .{
            .label = ui.fmt("{d}%", .{percent}),
            .checked = self.zoom == percent,
            .onClick = ui.bind(setZoom, percent),
        };
    }

    fn flipWrap(self: *App) void {
        self.wrap = !self.wrap;
    }

    fn setZoom(self: *App, percent: u32) void {
        self.zoom = percent;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Menu", .width = 480, .height = 300 });
    try app.run();
}
