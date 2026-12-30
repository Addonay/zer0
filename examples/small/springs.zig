//! Springs (`zig build run-springs`). Click the panel to send the ball and the
//! bar to the next of three places. Click again before they arrive: they turn
//! round and keep their speed. The sliders change the spring.
const std = @import("std");
const zer0 = @import("zer0");

const Springs = struct {
    pub const Action = union(enum) { next, response: f32, bounce: f32 };

    place: zer0.Cell(u8),
    response: zer0.Cell(f32),
    bounce: zer0.Cell(f32),

    pub fn init(graph: *zer0.Graph) !Springs {
        return .{ .place = try .create(graph, 0), .response = try .create(graph, 450), .bounce = try .create(graph, 0.4) };
    }

    pub fn view(self: *Springs, v: *zer0.View(Action)) !void {
        const place = try v.read(self.place);
        const response = try v.read(self.response);
        const bounce = try v.read(self.bounce);
        const animate: zer0.ui.view.Animate = .{ .curve = .{ .spring = .{ .response_ms = response, .bounce = bounce } }, .size = true };

        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 18 });
        var stage = try page.interactive(.stage, .{ .width = .{ .px = 420 }, .padding = .all(20), .gap = 18, .corner_radius = 12, .background = .theme(.surface) }, .{ .accessible_name = "Move", .activate = .next });
        _ = try stage.panel(.ball, .{
            .width = .{ .px = 36 },
            .height = .{ .px = 36 },
            .corner_radius = 18,
            .background = .val(.rgbHex(0x3e63dd, 1)),
            .translate_x = .val(@as(f32, @floatFromInt(place)) * 172),
            .animate = animate,
            .pointer_transparent = true,
        });
        _ = try stage.panel(.bar, .{
            .width = .{ .px = ([_]f32{ 80, 380, 180 })[place] },
            .height = .{ .px = 28 },
            .corner_radius = 6,
            .background = .val(.rgbHex(([_]u24{ 0xf97316, 0x22c55e, 0xa855f7 })[place], 1)),
            .animate = animate,
            .pointer_transparent = true,
        });
        var buf: [32]u8 = undefined;
        inline for (.{
            .{ .response, "Response", "{d:.0} ms", response, 100, 1200, 50 },
            .{ .bounce, "Bounce", "{d:.2}", bounce, -0.5, 0.9, 0.05 },
        }) |s| {
            var row = try page.row(s[0], .{ .gap = 12, .align_items = .center });
            try row.label(.name, s[1], .{ .width = .{ .px = 80 } });
            try row.slider(.slider, .{ .accessible_name = s[1], .value = .val(s[3]), .min = s[4], .max = s[5], .step = s[6], .change = .to(s[0]), .width = .{ .px = 220 } });
            try row.label(.value, try std.fmt.bufPrint(&buf, s[2], .{s[3]}), .{ .color = .theme(.muted) });
        }
    }

    pub fn onAction(self: *Springs, act: Action) !void {
        switch (act) {
            .next => try self.place.set((try self.place.get() + 1) % 3),
            .response => |r| try self.response.set(r),
            .bounce => |b| try self.bounce.set(b),
        }
    }
};

pub const main = zer0.entry(Springs, .{ .title = "Springs", .app_id = "zer0-springs", .width = 480, .height = 300 });

test "a press sends the ball on, and it arrives" {
    var h = try zer0.testing.Harness(Springs).init(std.testing.allocator, std.testing.io, .init(480, 300));
    defer h.deinit();
    const small = (try h.rectOf(.bar)).size.width;
    try h.click(.stage);
    try std.testing.expectEqual(1, try h.app().place.get());
    try h.advance(4000);
    try std.testing.expect((try h.rectOf(.bar)).size.width > small + 250);
}
