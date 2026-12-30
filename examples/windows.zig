//! Several windows in one app (`zig build run-windows`).
//!
//! The main window opens document windows that belong to it. Each window has
//! its own app value and state; what they share is `Shared`, passed as the
//! init context. A document with changes refuses to close until saved.
const std = @import("std");
const zer0 = @import("zer0");

const Shared = struct {
    application: *zer0.Application,
    opened: usize = 0,
};

const MainWindow = struct {
    pub const Action = enum { open, quit };

    shared: *Shared,
    window: ?*zer0.AppWindow = null,
    count: zer0.Cell(i64),

    pub fn initWith(_: std.mem.Allocator, graph: *zer0.Graph, shared: *Shared) !MainWindow {
        return .{ .shared = shared, .count = try .create(graph, 0) };
    }

    pub fn onWindowOpen(self: *MainWindow, window: *zer0.AppWindow) !void {
        self.window = window;
    }

    pub fn view(self: *MainWindow, v: *zer0.View(Action)) !void {
        var root = try v.column(.app, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 14 });
        try root.label(.title, "Documents", .{ .role = .heading1, .heading_level = 1, .font_size = 22 });
        var row = try root.row(.opened, .{ .gap = 8, .align_items = .center });
        try row.label(.caption, "Opened so far:", .{});
        try row.number(.count, self.count, .{});
        try root.button(.open, .{ .label = "New document", .variant = .primary, .activate = .open });
        try root.button(.quit, .{ .label = "Quit", .variant = .quiet, .activate = .quit });
    }

    pub fn onAction(self: *MainWindow, action: Action) !void {
        switch (action) {
            .open => {
                self.shared.opened += 1;
                try self.count.set(@intCast(self.shared.opened));
                var title: [64]u8 = undefined;
                _ = try self.shared.application.open(DocumentWindow, self.shared.opened, .{
                    .title = try std.fmt.bufPrint(&title, "Document {d}", .{self.shared.opened}),
                    .app_id = "zer0-windows",
                    .width = 360,
                    .height = 220,
                    .parent = if (self.window) |w| w.window.id else .none,
                });
            },
            .quit => self.shared.application.quit(),
        }
    }
};

const DocumentWindow = struct {
    pub const Action = enum { change, save };

    number: usize,
    window: ?*zer0.AppWindow = null,
    changes: zer0.Cell(i64),

    pub fn initWith(_: std.mem.Allocator, graph: *zer0.Graph, number: usize) !DocumentWindow {
        return .{ .number = number, .changes = try .create(graph, 0) };
    }

    pub fn onWindowOpen(self: *DocumentWindow, window: *zer0.AppWindow) !void {
        self.window = window;
    }

    pub fn view(self: *DocumentWindow, v: *zer0.View(Action)) !void {
        var root = try v.column(.app, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 14 });
        var row = try root.row(.state, .{ .gap = 8, .align_items = .center });
        try row.label(.caption, "Unsaved changes:", .{});
        try row.number(.changes, self.changes, .{});
        try root.button(.change, .{ .label = "Change", .activate = .change });
        try root.button(.save, .{ .label = "Save", .variant = .primary, .activate = .save });
    }

    pub fn onAction(self: *DocumentWindow, action: Action) !void {
        try self.changes.set(switch (action) {
            .change => try self.changes.get() + 1,
            .save => 0,
        });
        try self.retitle("");
    }

    pub fn onCloseRequested(self: *DocumentWindow) !bool {
        if (try self.changes.get() == 0) return true;
        try self.retitle(" - save first");
        return false;
    }

    fn retitle(self: *DocumentWindow, note: []const u8) !void {
        var buf: [96]u8 = undefined;
        const mark = if (try self.changes.get() > 0) "*" else "";
        self.window.?.window.setTitle(try std.fmt.bufPrint(&buf, "{s}Document {d}{s}", .{ mark, self.number, note }));
    }
};

pub fn main(init: std.process.Init) !void {
    const application = try zer0.Application.init(init.gpa, init.io, .{ .app_id = "zer0-windows" });
    defer application.deinit();
    var shared: Shared = .{ .application = application };
    _ = try application.open(MainWindow, &shared, .{ .title = "zer0 windows", .app_id = "zer0-windows", .width = 420, .height = 260 });
    try application.run();
}
