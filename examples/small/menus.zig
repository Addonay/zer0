//! A menu bar (`zig build run-menus`): items with a check, one that is
//! disabled, a menu in a menu, and a right-click menu. The shortcut shown
//! beside Quit works because the page has it too.
const Menus = struct {
    const UI = z.UI(Menus);
    const Mode = enum { list, grid, columns };

    window: ?*z.Window = null,
    mode: Mode = .list,
    sidebar: bool = true,

    pub fn onOpen(self: *Menus, window: *z.Window) void {
        self.window = window;
    }

    pub fn view(self: *const Menus, ui: *UI) UI.Node {
        var modes: [3]UI.MenuItem = undefined;
        for (std.enums.values(Mode), &modes) |mode, *item| item.* = .{
            .label = @tagName(mode),
            .checked = self.mode == mode,
            .onClick = ui.bind(show, mode),
        };
        return ui.col(.{
            .style = s.fill(),
            .shortcuts = &.{.{ .key = .key_q, .ctrl = true, .onPress = quit }},
            .children = &.{
                ui.menuBar(.{
                    .label = "Main menu",
                    .style = s.p(1).bg(.surface),
                    .menus = &.{
                        .{ .label = "File", .items = &.{
                            .{ .label = "Save", .shortcut = "Ctrl+S", .enabled = false },
                            .divider,
                            .{ .label = "Quit", .shortcut = "Ctrl+Q", .onClick = quit },
                        } },
                        .{ .label = "View", .items = &.{
                            .{
                                .label = "Sidebar",
                                .checked = self.sidebar,
                                .keep_open = true,
                                .onClick = flipSidebar,
                            },
                            .{ .label = "Show as", .items = &modes },
                        } },
                    },
                }),
                ui.row(.{ .style = s.grow(), .children = &.{
                    if (self.sidebar) sidebar_(ui) else .empty,
                    ui.col(.{
                        .style = s.grow().center(),
                        .menu = &modes,
                        .children = &.{
                            ui.text(.{
                                .value = ui.fmt("Shown as {t}", .{self.mode}),
                                .style = s.text(.lg),
                            }),
                            ui.text(.{ .value = "Right-click here", .style = s.fg(.muted) }),
                        },
                    }),
                } }),
            },
        });
    }

    fn sidebar_(ui: *UI) UI.Node {
        return ui.col(.{ .style = s.w(32).p(3.5).bg(.surface), .children = &.{
            ui.text(.{ .value = "Sidebar", .style = s.fg(.muted) }),
        } });
    }

    fn show(self: *Menus, mode: Mode) void {
        self.mode = mode;
    }

    fn flipSidebar(self: *Menus) void {
        self.sidebar = !self.sidebar;
    }

    fn quit(self: *Menus) void {
        self.window.?.close();
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-menus" });
    defer app.deinit();

    var menus: Menus = .{};
    _ = try app.open(&menus, .{ .title = "Menus", .width = 520, .height = 340 });
    try app.run();
}
