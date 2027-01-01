//! The smallest window: centred text and a row of coloured squares
//! (`zig build run-hello-world`).
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-hello-world" });
    defer app.deinit();

    var hello: Hello = .{};
    _ = try app.open(&hello, .{ .title = "Hello, World!", .width = 500, .height = 300 });
    try app.run();
}

const Hello = struct {
    const UI = z.UI(Hello);
    const colors = [_]u24{ 0xe5484d, 0x46a758, 0x3e63dd, 0xffd60a, 0x000000, 0xffffff };

    pub fn view(_: *const Hello, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3.5),
            .children = &.{
                ui.text(.{ .value = "Hello, World!", .style = s.text(.xl).font(.semibold) }),
                squares(ui),
            },
        });
    }

    fn squares(ui: *UI) UI.Node {
        var row = ui.beginRow(.{ .style = s.gap(2) });
        for (colors) |rgb| {
            row.append(ui.box(.{
                .style = s.size(8).rounded(.md).bg(.hex(rgb)).border(.border),
            }));
        }
        return row.end();
    }
};
