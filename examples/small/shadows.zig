//! Box shadows (`zig build run-shadows`): how blur, spread, offset and shape
//! change them, shadows on one side, inside the box, and from the theme.
const Shadows = struct {
    const UI = z.UI(Shadows);
    const Sample = struct { []const u8, z.Style };
    const Group = struct { name: []const u8, samples: []const Sample };
    const soft = 0x00000059;

    const groups = [_]Group{
        .{ .name = "Shape", .samples = &.{
            .{ "Square", s.rounded(.none).shadowWith(.{ .y = 4, .blur = 16, .color = soft }) },
            .{ "Rounded", s.rounded(.xl).shadowWith(.{ .y = 4, .blur = 16, .color = soft }) },
            .{ "Pill", s.rounded(.full).shadowWith(.{ .y = 4, .blur = 16, .color = soft }) },
        } },
        .{ .name = "Blur", .samples = &.{
            .{ "0", s.shadowWith(.{ .y = 6, .blur = 0, .color = soft }) },
            .{ "8", s.shadowWith(.{ .y = 6, .blur = 8, .color = soft }) },
            .{ "16", s.shadowWith(.{ .y = 6, .blur = 16, .color = soft }) },
            .{ "32", s.shadowWith(.{ .y = 6, .blur = 32, .color = soft }) },
        } },
        .{ .name = "Spread", .samples = &.{
            .{ "-6", s.shadowWith(.{ .y = 8, .blur = 16, .spread = -6, .color = soft }) },
            .{ "0", s.shadowWith(.{ .y = 8, .blur = 16, .color = soft }) },
            .{ "6", s.shadowWith(.{ .y = 8, .blur = 16, .spread = 6, .color = soft }) },
            .{ "12", s.shadowWith(.{ .y = 8, .blur = 16, .spread = 12, .color = soft }) },
        } },
        .{ .name = "Side", .samples = &.{
            .{ "Left", s.shadowWith(.{ .x = -10, .blur = 16, .color = soft }) },
            .{ "Right", s.shadowWith(.{ .x = 10, .blur = 16, .color = soft }) },
            .{ "Above", s.shadowWith(.{ .y = -10, .blur = 16, .color = soft }) },
            .{ "Below", s.shadowWith(.{ .y = 10, .blur = 16, .color = soft }) },
        } },
        .{ .name = "More", .samples = &.{
            .{ "Inside", s.shadowInside(.{ .y = 4, .blur = 10, .color = soft }) },
            .{ "Colour", s.shadowWith(.{ .y = 8, .blur = 20, .color = 0x3e63ddb0 }) },
            .{ "Both", s.shadowInside(.{ .y = 3, .blur = 6, .color = soft })
                .shadowWith(.{ .y = 8, .blur = 20, .color = 0xe5484db0 }) },
        } },
        .{ .name = "Theme", .samples = &.{
            .{ ".sm", s.shadow(.sm) },
            .{ ".md", s.shadow(.md) },
            .{ ".lg", s.shadow(.lg) },
            .{ ".xl", s.shadow(.xl) },
        } },
    };

    pub fn view(_: *const Shadows, ui: *UI) UI.Node {
        const box = s.w(24).h(16).center().rounded(.md).bg(.white);
        var page = ui.beginScroll(.{ .style = s.fill().p(6).gap(8) });
        for (groups) |group| {
            var row = ui.beginRow(.{ .style = s.gap(9).items(.center).rigid() });
            row.append(ui.text(.{ .value = group.name, .style = s.w(15).font(.semibold) }));
            for (group.samples) |sample| {
                const name, const shadow = sample;
                row.append(ui.col(.{ .style = box.with(shadow), .children = &.{
                    ui.text(.{ .value = name, .style = s.text(.sm).fg(.black) }),
                } }));
            }
            page.append(row.end());
        }
        return page.end();
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-shadows" });
    defer app.deinit();

    var shadows: Shadows = .{};
    _ = try app.open(&shadows, .{ .title = "Shadows", .width = 720, .height = 640 });
    try app.run();
}
