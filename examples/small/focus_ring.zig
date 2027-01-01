//! When to show what has focus (`zig build run-focus-ring`). Every control
//! draws a ring once the keyboard is used, and none after a click. A border of
//! your own in `focus` shows for both. Click the two boxes, then press Tab.
const FocusRing = struct {
    const UI = z.UI(FocusRing);

    pub fn view(_: *const FocusRing, ui: *UI) UI.Node {
        const box = s.wFull().h(18).center().rounded(.lg).bg(.surface)
            .border(.transparent).borderPx(3).hover(s.bg(.border));
        return ui.col(.{ .style = s.fill().p(7).gap(4), .children = &.{
            ui.text(.{
                .value = "Click a box, then press Tab and Shift+Tab.",
                .style = s.fg(.muted),
            }),
            ui.button(.{
                .label = "Its own border, after a click and after a key",
                .variant = .bare,
                .style = box.focus(s.border(.warning)),
            }),
            ui.button(.{
                .label = "Only the ring, and only after a key",
                .variant = .bare,
                .style = box,
            }),
            ui.row(.{ .style = s.gap(2.5), .children = &.{
                ui.button(.{ .label = "Save" }),
                ui.button(.{ .label = "Cancel", .variant = .ghost }),
            } }),
        } });
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-focus-ring" });
    defer app.deinit();

    var focusRing: FocusRing = .{};
    _ = try app.open(&focusRing, .{ .title = "Focus ring", .width = 480, .height = 330 });
    try app.run();
}
