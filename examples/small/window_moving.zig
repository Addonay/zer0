//! Moving a window by its own content (`zig build run-window-moving`): the
//! system's title bar, one drawn by the app that moves the window, one that
//! does not, and a handle in the middle of the page.
pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-window-moving" });
    defer app.deinit();

    var windows = [_]Moving{
        .{ .title = "The system's title bar" },
        .{ .title = "Own title bar, moves", .own_bar = true },
        .{ .title = "Own title bar, stays", .own_bar = true, .movable = false },
    };
    for (&windows) |*window| _ = try app.open(window, .{
        .title = window.title,
        .width = 320,
        .height = 220,
        .titlebar = if (window.own_bar) .custom else .system,
    });
    try app.run();
}

const Moving = struct {
    const UI = z.UI(Moving);

    title: []const u8,
    own_bar: bool = false,
    movable: bool = true,
    window: ?*z.Window = null,

    pub fn onOpen(self: *Moving, window: *z.Window) void {
        self.window = window;
    }

    pub fn view(self: *const Moving, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill(), .children = &.{
            if (self.own_bar) self.bar(ui) else .empty,
            ui.col(.{ .style = s.grow().center().gap(3), .children = &.{
                ui.text(.{ .value = self.title, .style = s.font(.semibold) }),
                if (self.movable) handle(ui) else .empty,
            } }),
        } });
    }

    /// `titleBar` does the same and more. This is all it takes to move one.
    fn bar(self: *const Moving, ui: *UI) UI.Node {
        return ui.row(.{
            .style = s.h(9).px(3).items(.center).rigid().bg(.surface),
            .moves_window = self.movable,
            .children = &.{
                ui.text(.{ .value = self.title, .style = s.grow() }),
                ui.iconButton(.{
                    .icon = .close,
                    .label = "Close",
                    .size = .sm,
                    .onClick = close,
                }),
            },
        });
    }

    fn handle(ui: *UI) UI.Node {
        return ui.row(.{
            .style = s.px(4.5).py(3).rounded(.lg).bg(.surface).cursor(.grab),
            .moves_window = true,
            .children = &.{ui.text(.{ .value = "Drag here too" })},
        });
    }

    fn close(self: *Moving) void {
        self.window.?.close();
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;
