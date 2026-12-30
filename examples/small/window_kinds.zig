//! The kinds of window an app can open (`zig build run-window-kinds`): plain,
//! belonging to another, on top of all others, of a fixed size, without a
//! frame, see-through, and opened hidden to be shown later.
const std = @import("std");
const zer0 = @import("zer0");

const Kind = enum { normal, dialog, on_top, fixed, no_frame, see_through, hidden };
const names = [_][]const u8{ "Normal", "Belongs to this one", "Always on top", "Fixed size", "Own title bar", "See-through", "Shown after 2 seconds" };

const Main = struct {
    pub const Action = union(enum) { open: Kind, turn, ask, answered: bool };

    application: *zer0.Application,
    window: ?*zer0.AppWindow = null,
    asking: zer0.Cell(bool),

    pub fn initWith(_: std.mem.Allocator, graph: *zer0.Graph, application: *zer0.Application) !Main {
        return .{ .application = application, .asking = try .create(graph, false) };
    }

    pub fn onWindowOpen(self: *Main, window: *zer0.AppWindow) !void {
        self.window = window;
    }

    pub fn view(self: *Main, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 16 });
        try page.heading(.title, "Open a window", .{ .font_size = 18, .weight = 600 });
        var kinds = try page.row(.kinds, .{ .gap = 10, .flex_wrap = .wrap });
        inline for (comptime std.enums.values(Kind)) |k| {
            try kinds.button(k, .{ .label = names[@backingInt(k)], .variant = .secondary, .activate = .{ .open = k } });
        }
        try page.heading(.this, "This window", .{ .font_size = 18, .weight = 600 });
        var here = try page.row(.here, .{ .gap = 10 });
        try here.button(.turn, .{ .label = "Swap width and height", .variant = .secondary, .activate = .turn });
        try here.button(.ask, .{ .label = "Ask something", .variant = .secondary, .activate = .ask });
        if (try v.read(self.asking)) {
            try page.confirm(.question, .{ .title = "Are you sure?", .message = "Nothing happens either way.", .confirm = .{ .answered = true }, .cancel = .{ .answered = false } });
        }
    }

    pub fn onAction(self: *Main, act: Action) !void {
        const window = self.window orelse return;
        switch (act) {
            .open => |k| _ = try self.application.open(Child, k, .{
                .title = names[@backingInt(k)],
                .app_id = "zer0-window-kinds",
                .width = 300,
                .height = 220,
                .parent = if (k == .dialog) window.window.id else .none,
                .always_on_top = k == .on_top,
                .resizable = k != .fixed,
                .custom_chrome = k == .no_frame,
                .transparent = k == .see_through,
                .visible = k != .hidden,
            }),
            .turn => {
                const size = window.window.logicalSize();
                window.window.setSize(.{ .width = size.height, .height = size.width });
            },
            .ask => try self.asking.set(true),
            .answered => try self.asking.set(false),
        }
    }
};

const Child = struct {
    pub const Action = enum { close, show };

    kind: Kind,
    window: ?*zer0.AppWindow = null,

    pub fn initWith(_: std.mem.Allocator, _: *zer0.Graph, kind: Kind) !Child {
        return .{ .kind = kind };
    }

    pub fn onWindowOpen(self: *Child, window: *zer0.AppWindow) !void {
        self.window = window;
    }

    pub fn onStart(self: *Child, ui: zer0.Ui(Action)) !void {
        if (self.kind == .hidden) _ = ui.after(2000, .show);
    }

    pub fn view(self: *Child, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .background = if (self.kind == .see_through) .val(.rgbHex(0x3e63dd, 0.45)) else .theme(.background) });
        if (self.kind == .no_frame) _ = try page.titleBar(.bar, .{ .title = "Own title bar" });
        var body = try page.column(.body, .{ .flex_grow = 1, .padding = .all(20), .gap = 12, .align_items = .start });
        try body.label(.kind, names[@backingInt(self.kind)], .{ .weight = 600 });
        try body.button(.close, .{ .label = "Close", .activate = .close });
    }

    pub fn onAction(self: *Child, act: Action) !void {
        const window = self.window orelse return;
        switch (act) {
            .close => window.close(),
            .show => window.window.setVisible(true),
        }
    }
};

pub fn main(init: std.process.Init) !void {
    const application = try zer0.Application.init(init.gpa, init.io, .{ .app_id = "zer0-window-kinds" });
    defer application.deinit();
    _ = try application.open(Main, application, .{ .title = "Window kinds", .app_id = "zer0-window-kinds", .width = 560, .height = 340 });
    try application.run();
}
