//! Where Tab goes (`zig build run-tab-order`). Tab follows the order controls
//! are written in and skips the ones that are disabled or no `tab_stop`. A
//! toolbar is one stop, and the arrow keys move in it. An app can move the
//! focus itself, by name or to the next control.
const TabOrder = struct {
    pub const Key = enum { start, two, three, four, jump };
    const UI = z.UI(TabOrder);

    window: ?*z.Window = null,
    last: ?u8 = null,

    pub fn onOpen(self: *TabOrder, window: *z.Window) void {
        self.window = window;
        window.focus(.start);
    }

    pub fn view(self: *const TabOrder, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().p(6).gap(3.5), .children = &.{
            ui.text(.{
                .value = if (self.last) |n|
                    ui.fmt("You pressed {d}", .{n})
                else
                    "Tab and Shift+Tab move the focus",
                .style = s.fg(.muted),
            }),
            ui.button(.{
                .key = .start,
                .label = "1  Focused at the start",
                .onClick = ui.bind(press, 1),
            }),
            ui.button(.{ .label = "Disabled, skipped", .enabled = false }),
            ui.button(.{
                .label = "Can be clicked, but Tab passes it by",
                .variant = .secondary,
                .tab_stop = false,
                .onClick = ui.bind(press, 0),
            }),
            ui.toolbar(.{
                .label = "Numbers",
                .style = s.gap(2),
                .children = &.{
                    number(ui, .two, "2", 2),
                    number(ui, .three, "3", 3),
                    number(ui, .four, "4", 4),
                },
            }),
            ui.row(.{ .style = s.gap(2), .children = &.{
                ui.button(.{
                    .label = "Focus the previous",
                    .variant = .ghost,
                    .onClick = previous,
                }),
                ui.button(.{ .label = "Focus the next", .variant = .ghost, .onClick = next }),
                ui.button(.{
                    .key = .jump,
                    .label = "Jump to 3",
                    .variant = .ghost,
                    .onClick = jump,
                }),
            } }),
        } });
    }

    fn number(ui: *UI, key: Key, label: []const u8, n: u8) UI.Node {
        return ui.button(.{
            .key = key,
            .label = label,
            .variant = .secondary,
            .onClick = ui.bind(press, n),
            .style = s.grow(),
        });
    }

    fn press(self: *TabOrder, n: u8) void {
        self.last = n;
    }

    fn previous(self: *TabOrder) void {
        self.window.?.focusPrevious();
    }

    fn next(self: *TabOrder) void {
        self.window.?.focusNext();
    }

    fn jump(self: *TabOrder) void {
        self.window.?.focus(.three);
    }
};

test "Tab skips what is disabled or not a stop" {
    const t = std.testing;
    var order: TabOrder = .{};
    var app = z.testing.application(t.allocator, t.io, .{});
    defer app.deinit();
    const window = try app.open(&order, .{ .width = 520, .height = 340 });
    const user = z.testing.user(TabOrder, window);

    try t.expect(try user.isFocused(.start));
    try user.press(.tab, .{});
    try t.expect(try user.isFocused(.two));
    try user.press(.arrow_right, .{});
    try t.expect(try user.isFocused(.three));
    try user.press(.tab, .{ .shift = true });
    try t.expect(try user.isFocused(.start));
    try user.click(.jump);
    try t.expect(try user.isFocused(.three));
}
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-tab-order" });
    defer app.deinit();

    var tabOrder: TabOrder = .{};
    _ = try app.open(&tabOrder, .{ .title = "Tab order", .width = 520, .height = 340 });
    try app.run();
}
