//! A popover that opens another (`zig build run-popovers`). Escape or a press
//! outside closes the one on top; closing the first closes both.
const std = @import("std");
const zer0 = @import("zer0");

const Popovers = struct {
    pub const Action = enum { more };

    count: zer0.Cell(u32),

    pub fn init(graph: *zer0.Graph) !Popovers {
        return .{ .count = try .create(graph, 0) };
    }

    pub fn view(self: *Popovers, v: *zer0.View(Action)) !void {
        const count = try v.read(self.count);
        var buf: [32]u8 = undefined;
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(28), .gap = 12, .align_items = .start });
        try page.label(.count, try std.fmt.bufPrint(&buf, "Counted to {d}", .{count}), .{});
        try page.button(.open, .{ .label = "Open" });
        if (try page.popover(.first, .{ .accessible_name = "First" })) |p| {
            var first = p;
            try first.label(.text, "Popovers can hold any widget.", .{});
            try first.button(.count_up, .{ .label = "Count", .variant = .secondary, .activate = .more });
            try first.button(.deeper, .{ .label = "Go deeper", .variant = .secondary });
            if (try first.popover(.second, .{ .side = .right, .accessible_name = "Second" })) |q| {
                var second = q;
                try second.label(.text, "The second level.", .{});
                try second.textField(.field, .{ .placeholder = "Type here", .width = .{ .px = 180 } });
            }
        }
    }

    pub fn onAction(self: *Popovers, act: Action) !void {
        switch (act) {
            .more => try self.count.set(try self.count.get() + 1),
        }
    }
};

pub const main = zer0.entry(Popovers, .{ .title = "Popovers", .app_id = "zer0-popovers", .width = 560, .height = 360 });

test "both levels open, and Escape closes them one at a time" {
    var h = try zer0.testing.Harness(Popovers).init(std.testing.allocator, std.testing.io, .init(560, 360));
    defer h.deinit();
    try h.click(.open);
    try h.advance(300);
    try h.click(.deeper);
    try h.advance(300);
    try std.testing.expectEqual(2, h.openSurfaces());
    try h.key(.escape, .{});
    try h.advance(300);
    try std.testing.expectEqual(1, h.openSurfaces());
    try h.key(.escape, .{});
    try h.advance(300);
    try std.testing.expectEqual(0, h.openSurfaces());
}
