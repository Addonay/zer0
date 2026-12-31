//! Every look a button has, one that is off and one that is busy.
const std = @import("std");
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { press };

    presses: zer0.Cell(u32),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .presses = try .create(graph, 0) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const presses = try v.read(self.presses);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        var row = try page.row(.looks, .{ .gap = 8, .flex_wrap = .wrap, .justify_content = .center });
        try row.button(.primary, .{ .label = "Primary", .activate = .press });
        try row.button(.secondary, .{ .label = "Secondary", .variant = .secondary, .activate = .press });
        try row.button(.quiet, .{ .label = "Quiet", .variant = .quiet, .activate = .press });
        try row.button(.bare, .{ .label = "Bare", .variant = .bare, .activate = .press });
        try row.button(.destructive, .{ .label = "Delete", .variant = .destructive, .activate = .press });
        var states = try page.row(.states, .{ .gap = 8 });
        try states.button(.off, .{ .label = "Disabled", .enabled = .val(false) });
        try states.button(.busy, .{ .label = "Saving", .busy = true });

        var buf: [32]u8 = undefined;
        try page.label(.count, try std.fmt.bufPrint(&buf, "Pressed {d} times", .{presses}), .{ .color = .theme(.muted) });
    }

    pub fn onAction(self: *App, action: Action) !void {
        switch (action) {
            .press => try self.presses.set(try self.presses.get() + 1),
        }
    }
};

pub const main = zer0.entry(App, .{ .title = "Button", .width = 480, .height = 300 });
