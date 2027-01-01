//! Boxes inside boxes, fifty deep, to see that nesting is cheap and nothing
//! overflows (`zig build run-deep-tree`).
const DeepTree = struct {
    const UI = z.UI(DeepTree);
    const depth = 50;
    const colors = [_]u24{ 0x3e63dd, 0x46a758, 0xf5a524, 0xe5484d, 0x8e4ec6 };

    pub fn view(_: *const DeepTree, ui: *UI) UI.Node {
        // From the inside out.
        var node = ui.number(.{ .value = depth, .style = s.fg(.white).text(.sm) });
        for (0..depth) |i| node = ui.col(.{
            .style = s.grow().p(1).rounded(.sm).bg(.hex(colors[i % colors.len])),
            .children = &.{node},
        });
        return ui.col(.{ .style = s.fill().p(3), .children = &.{node} });
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-deep-tree" });
    defer app.deinit();

    var deepTree: DeepTree = .{};
    _ = try app.open(&deepTree, .{ .title = "Deep tree", .width = 640, .height = 560 });
    try app.run();
}
