//! A popover that opens another (`zig build run-popovers`). Escape or a press
//! outside closes the one on top; closing the first closes both.
const Popovers = struct {
    pub const Key = enum { open, deeper, words };
    const UI = z.UI(Popovers);

    count: u32 = 0,
    words: z.TextBuffer(64) = .{},

    pub fn view(self: *const Popovers, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().p(7).gap(3).items(.start), .children = &.{
            ui.text(.{ .value = ui.fmt("Counted to {d}", .{self.count}) }),
            ui.popover(.{
                .label = "First",
                .trigger = ui.button(.{ .key = .open, .label = "Open" }),
                .content = self.first(ui),
            }),
        } });
    }

    fn first(self: *const Popovers, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.gap(2.5), .children = &.{
            ui.text(.{ .value = "Popovers can hold any widget." }),
            ui.button(.{ .label = "Count", .variant = .secondary, .onClick = increment }),
            ui.popover(.{
                .label = "Second",
                .side = .right,
                .trigger = ui.button(.{
                    .key = .deeper,
                    .label = "Go deeper",
                    .variant = .secondary,
                }),
                .content = ui.col(.{ .style = s.gap(2.5), .children = &.{
                    ui.text(.{ .value = "The second level." }),
                    ui.input(.{
                        .key = .words,
                        .label = "Words",
                        .placeholder = "Type here",
                        .value = self.words.text(),
                        .onChange = write,
                        .style = s.wPx(180),
                    }),
                } }),
            }),
        } });
    }

    fn increment(self: *Popovers) void {
        self.count += 1;
    }

    fn write(self: *Popovers, text: []const u8) void {
        self.words.set(text);
    }
};

test "both levels open, and Escape closes them one at a time" {
    const t = std.testing;
    var popovers: Popovers = .{};
    var app = z.testing.application(t.allocator, t.io, .{});
    defer app.deinit();
    const window = try app.open(&popovers, .{ .width = 560, .height = 360 });
    const user = z.testing.user(Popovers, window);

    try user.click(.open);
    try user.wait(300);
    try user.click(.deeper);
    try user.wait(300);
    try t.expect(try user.isShown(.words));
    try user.press(.escape, .{});
    try user.wait(300);
    try t.expect(!try user.isShown(.words));
    try t.expect(try user.isShown(.deeper));
    try user.press(.escape, .{});
    try user.wait(300);
    try t.expect(!try user.isShown(.deeper));
}
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-popovers" });
    defer app.deinit();

    var popovers: Popovers = .{};
    _ = try app.open(&popovers, .{ .title = "Popovers", .width = 560, .height = 360 });
    try app.run();
}
