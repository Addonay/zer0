//! A menu bar (`zig build run-menus`): items with a check, one that is
//! disabled, a menu in a menu, and a right-click menu. The shortcuts shown
//! beside the items are handled in `onKeyEvent`.
const std = @import("std");
const zer0 = @import("zer0");

const Mode = enum { list, grid, columns };

const Menus = struct {
    pub const Action = union(enum) { mode: Mode, sidebar, quit };
    const View = zer0.View(Action);

    window: ?*zer0.AppWindow = null,
    mode: zer0.Cell(Mode),
    sidebar: zer0.Cell(bool),

    pub fn init(graph: *zer0.Graph) !Menus {
        return .{ .mode = try .create(graph, .list), .sidebar = try .create(graph, true) };
    }

    pub fn onWindowOpen(self: *Menus, window: *zer0.AppWindow) !void {
        self.window = window;
    }

    pub fn view(self: *Menus, v: *View) !void {
        const mode = try v.read(self.mode);
        const sidebar = try v.read(self.sidebar);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill });
        var bar = try page.menuBar(.menus, .{ .accessible_name = "Main menu", .container = .{ .padding = .all(4), .background = .theme(.surface) } });
        if (try bar.menu(.file, .{ .label = "File", .chevron = false })) |m| {
            var menu = m;
            try menu.menuItem(.save, .{ .label = "Save", .shortcut = "Ctrl+S", .enabled = false });
            try menu.menuDivider(.line);
            try menu.menuItem(.quit, .{ .label = "Quit", .shortcut = "Ctrl+Q", .activate = .quit });
        }
        if (try bar.menu(.view, .{ .label = "View", .chevron = false })) |m| {
            var menu = m;
            try menu.menuItem(.sidebar, .{ .label = "Sidebar", .checked = sidebar, .keep_open = true, .activate = .sidebar });
            if (try menu.submenu(.mode, .{ .label = "Show as" })) |s| {
                var sub = s;
                inline for (comptime std.enums.values(Mode)) |it| {
                    try sub.menuItem(it, .{ .label = @tagName(it), .checked = mode == it, .activate = .{ .mode = it } });
                }
            }
        }
        var body = try page.row(.body, .{ .flex_grow = 1 });
        if (sidebar) {
            var side = try body.column(.side, .{ .width = .{ .px = 130 }, .padding = .all(14), .background = .theme(.surface) });
            try side.label(.name, "Sidebar", .{ .color = .theme(.muted) });
        }
        var main_part = try body.column(.main, .{ .flex_grow = 1, .align_items = .center, .justify_content = .center });
        var buf: [32]u8 = undefined;
        try main_part.label(.mode, try std.fmt.bufPrint(&buf, "Shown as {t}", .{mode}), .{ .font_size = 18 });
        try main_part.label(.hint, "Right-click here", .{ .color = .theme(.muted) });
        if (try body.contextMenu(.context, .{})) |m| {
            var menu = m;
            inline for (comptime std.enums.values(Mode)) |it| {
                try menu.menuItem(it, .{ .label = @tagName(it), .checked = mode == it, .activate = .{ .mode = it } });
            }
        }
    }

    pub fn onKeyEvent(self: *Menus, ev: zer0.KeyEvent) !bool {
        if (!ev.down or !ev.ctrl or ev.code != .key_q) return false;
        try self.onAction(.quit);
        return true;
    }

    pub fn onAction(self: *Menus, act: Action) !void {
        switch (act) {
            .mode => |m| try self.mode.set(m),
            .sidebar => try self.sidebar.set(!try self.sidebar.get()),
            .quit => if (self.window) |w| w.close(),
        }
    }
};

pub const main = zer0.entry(Menus, .{ .title = "Menus", .app_id = "zer0-menus", .width = 520, .height = 340 });

test "a submenu changes how things are shown" {
    var h = try zer0.testing.Harness(Menus).init(std.testing.allocator, std.testing.io, .init(520, 340));
    defer h.deinit();
    try h.click(.view);
    try h.advance(300);
    try h.click(.sidebar);
    try std.testing.expect(!try h.app().sidebar.get());
}
