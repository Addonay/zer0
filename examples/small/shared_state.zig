//! One value shown in two windows (`zig build run-shared-state`). Both point
//! to the same struct, and changing it in either shows in both.
pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-shared-state" });
    defer app.deinit();

    var shared: Shared = .{};
    var count: Panel = .{ .shared = &shared, .title = "Count", .times = 1 };
    var doubled: Panel = .{ .shared = &shared, .title = "Doubled", .times = 2 };
    for ([_]*Panel{ &count, &doubled }) |panel| {
        _ = try app.open(panel, .{ .title = panel.title, .width = 260, .height = 220 });
    }
    try app.run();
}

const Shared = struct { count: i64 = 1 };

const Panel = struct {
    const UI = z.UI(Panel);

    shared: *Shared,
    title: []const u8,
    times: i64,

    pub fn view(self: *const Panel, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().center().gap(3), .children = &.{
            ui.text(.{ .value = self.title, .style = s.fg(.muted) }),
            ui.number(.{
                .value = self.shared.count * self.times,
                .style = s.text(.xl3).font(.semibold),
            }),
            ui.row(.{ .style = s.gap(2), .children = &.{
                ui.iconButton(.{ .icon = .minus, .label = "Less", .onClick = less }),
                ui.iconButton(.{ .icon = .plus, .label = "More", .onClick = more }),
            } }),
        } });
    }

    fn less(self: *Panel) void {
        self.shared.count -= 1;
    }

    fn more(self: *Panel) void {
        self.shared.count += 1;
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;
