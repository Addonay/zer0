//! Popovers on every side of what opens them (`zig build run-anchors`). One
//! that would leave the window moves back into it.
const Anchors = struct {
    const UI = z.UI(Anchors);
    const Place = struct {
        name: []const u8,
        side: @FieldType(UI.PopoverOptions, "side"),
        alignment: @FieldType(UI.PopoverOptions, "alignment"),
    };
    const places = [_]?Place{
        .{ .name = "Above, start", .side = .top, .alignment = .start },
        .{ .name = "Above, centre", .side = .top, .alignment = .center },
        .{ .name = "Above, end", .side = .top, .alignment = .end },
        .{ .name = "Left", .side = .left, .alignment = .center },
        null,
        .{ .name = "Right", .side = .right, .alignment = .center },
        .{ .name = "Below, start", .side = .bottom, .alignment = .start },
        .{ .name = "Below, centre", .side = .bottom, .alignment = .center },
        .{ .name = "Below, end", .side = .bottom, .alignment = .end },
    };

    pub fn view(_: *const Anchors, ui: *UI) UI.Node {
        var buttons = ui.nodes();
        for (places) |place| {
            buttons.append(if (place) |p| anchored(ui, p) else ui.text(.{
                .value = "Press one",
                .style = s.fg(.muted).textCenter().place(.center),
            }));
        }
        return ui.col(.{ .style = s.fill().center(), .children = &.{
            ui.grid(.{
                .columns = .{ .tracks = &.{ .px(140), .px(140), .px(140) } },
                .style = s.gap(10),
                .children = buttons.all(),
            }),
        } });
    }

    fn anchored(ui: *UI, place: Place) UI.Node {
        return ui.popover(.{
            .label = place.name,
            .side = place.side,
            .alignment = place.alignment,
            .trigger = ui.button(.{
                .label = place.name,
                .variant = .secondary,
                .style = s.wPx(140).h(12),
            }),
            .content = ui.col(.{ .style = s.gap(1), .children = &.{
                ui.text(.{ .value = place.name, .style = s.font(.semibold) }),
                ui.text(.{ .value = "Escape closes it", .style = s.text(.sm).fg(.muted) }),
            } }),
        });
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-anchors" });
    defer app.deinit();

    var anchors: Anchors = .{};
    _ = try app.open(&anchors, .{ .title = "Anchors", .width = 640, .height = 440 });
    try app.run();
}
