//! A menu with a check, a menu in a menu, and an item in red.
const std = @import("std");
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { wrap, zoom: i32, quit };

    wrap: zer0.Cell(bool),
    zoom: zer0.Cell(i32),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .wrap = try .create(graph, true), .zoom = try .create(graph, 100) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const wrap = try v.read(self.wrap);
        const zoom = try v.read(self.zoom);
        var buf: [32]u8 = undefined;
        var page = try v.column(.page, .{ .width = .fill, .height = .fill });
        var bar = try page.menuBar(.menus, .{ .accessible_name = "Main menu", .container = .{ .padding = .all(4), .background = .theme(.surface) } });
        if (try bar.menu(.file, .{ .label = "File", .chevron = false })) |m| {
            var menu = m;
            try menu.menuItem(.new, .{ .label = "New", .shortcut = "Ctrl+N", .glyph = .plus });
            try menu.menuItem(.save, .{ .label = "Save", .shortcut = "Ctrl+S", .enabled = false });
            try menu.menuDivider(.line);
            try menu.menuItem(.quit, .{ .label = "Quit", .danger = true, .activate = .quit });
        }
        if (try bar.menu(.view, .{ .label = "View", .chevron = false })) |m| {
            var menu = m;
            try menu.menuItem(.wrap, .{ .label = "Word wrap", .checked = wrap, .keep_open = true, .activate = .wrap });
            if (try menu.submenu(.zoom, .{ .label = "Zoom" })) |s| {
                var sub = s;
                for ([_]i32{ 50, 100, 150, 200 }) |percent| {
                    try sub.menuItem(@as(u64, @intCast(percent)), .{ .label = try std.fmt.bufPrint(&buf, "{d}%", .{percent}), .checked = zoom == percent, .activate = .{ .zoom = percent } });
                }
            }
        }
        var body = try page.column(.body, .{ .flex_grow = 1, .align_items = .center, .justify_content = .center });
        try body.label(.state, try std.fmt.bufPrint(&buf, "Wrap {s}, zoom {d}%", .{ if (wrap) "on" else "off", zoom }), .{ .color = .theme(.muted) });
    }

    pub fn onAction(self: *App, action: Action) !void {
        switch (action) {
            .wrap => try self.wrap.set(!try self.wrap.get()),
            .zoom => |percent| try self.zoom.set(percent),
            .quit => {},
        }
    }
};

pub const main = zer0.entry(App, .{ .title = "Menu", .width = 480, .height = 300 });
