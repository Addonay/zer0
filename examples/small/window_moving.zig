//! Moving a window by its own content (`zig build run-window-moving`): the
//! system's title bar, one drawn by the app that moves the window, one that
//! does not, and a handle in the middle of the page.
const std = @import("std");
const zer0 = @import("zer0");

const Kind = struct { title: []const u8, custom: bool, movable: bool };
const kinds = [_]Kind{
    .{ .title = "The system's title bar", .custom = false, .movable = true },
    .{ .title = "Own title bar, moves", .custom = true, .movable = true },
    .{ .title = "Own title bar, stays", .custom = true, .movable = false },
};

const Moving = struct {
    pub const Action = enum { close };

    kind: Kind,
    window: ?*zer0.AppWindow = null,

    pub fn initWith(_: std.mem.Allocator, _: *zer0.Graph, kind: Kind) !Moving {
        return .{ .kind = kind };
    }

    pub fn onWindowOpen(self: *Moving, window: *zer0.AppWindow) !void {
        self.window = window;
    }

    pub fn view(self: *Moving, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .background = .theme(.background) });
        if (self.kind.custom) {
            // `window_drag` is all a title bar needs to move its window.
            var bar = try page.row(.bar, .{ .height = .{ .px = 36 }, .flex_shrink = 0, .padding = .symmetric(12, 0), .align_items = .center, .background = .theme(.surface), .window_drag = self.kind.movable });
            try bar.label(.title, self.kind.title, .{ .flex_grow = 1, .pointer_transparent = true });
            try bar.iconButton(.close, .{ .glyph = .close, .accessible_name = "Close", .activate = .close });
        }
        var body = try page.column(.body, .{ .flex_grow = 1, .align_items = .center, .justify_content = .center, .gap = 12 });
        try body.label(.kind, self.kind.title, .{ .weight = 600 });
        if (self.kind.movable) {
            var handle = try body.panel(.handle, .{ .padding = .symmetric(18, 12), .corner_radius = 10, .background = .theme(.surface_raised), .cursor = .grab, .window_drag = true });
            try handle.label(.text, "Drag here too", .{ .pointer_transparent = true });
        }
    }

    pub fn onAction(self: *Moving, _: Action) !void {
        if (self.window) |w| w.close();
    }
};

pub fn main(init: std.process.Init) !void {
    const application = try zer0.Application.init(init.gpa, init.io, .{ .app_id = "zer0-window-moving" });
    defer application.deinit();
    for (kinds) |k| _ = try application.open(Moving, k, .{ .title = k.title, .app_id = "zer0-window-moving", .width = 320, .height = 220, .custom_chrome = k.custom });
    try application.run();
}
