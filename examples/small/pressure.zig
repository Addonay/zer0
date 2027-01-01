//! How hard a pen presses (`zig build run-pressure`). Draw on the panel with a
//! tablet: the dot grows with the pressure. A mouse has none and shows zero.
const Pressure = struct {
    const UI = z.UI(Pressure);

    at: z.PointerInfo = .{},

    pub fn view(self: *const Pressure, ui: *UI) UI.Node {
        const at = self.at;
        const pressed = at.buttons != 0;
        return ui.col(.{ .style = s.fill().p(6).gap(3.5), .children = &.{
            ui.text(.{ .value = ui.fmt("{t}, {s}", .{
                at.source,
                if (pressed) "pressed" else "not pressed",
            }) }),
            ui.progress(.{
                .label = "Pressure",
                .value = at.pressure,
                .style = s.wFull(),
            }),
            ui.text(.{
                .value = ui.fmt("Pressure {d:.2}", .{at.pressure}),
                .style = s.fg(.muted),
            }),
            ui.box(.{
                .style = s.grow().wFull().rounded(.lg).clip().bg(.surface)
                    .cursor(.crosshair),
                .pointer = .{ .onDown = follow, .onMove = follow, .onUp = follow },
                .children = &.{if (pressed) dot(ui, at) else .empty},
            }),
        } });
    }

    fn dot(ui: *UI, at: z.PointerInfo) UI.Node {
        const radius = 6 + 40 * at.pressure;
        return ui.box(.{ .style = s.sizePx(radius * 2).rounded(.full).bg(.primary)
            .absolute(.{ .left = at.x - radius, .top = at.y - radius }) });
    }

    fn follow(self: *Pressure, pointer: z.PointerInfo) void {
        self.at = pointer;
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-pressure" });
    defer app.deinit();

    var pressure: Pressure = .{};
    _ = try app.open(&pressure, .{ .title = "Pressure", .width = 480, .height = 380 });
    try app.run();
}
