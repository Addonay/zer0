//! Desktop notifications (`zig build run-notifications`): one with buttons,
//! one that takes the place of the last, and taking one back. Clicks on them
//! come back to the app.
const Notifications = struct {
    const UI = z.UI(Notifications);

    window: ?*z.Window = null,
    /// The notification on screen, to replace or take back.
    shown: z.NotificationId = .none,
    posted: u32 = 0,
    answer: z.TextBuffer(64) = .init("What you do with it shows up here."),

    pub fn onOpen(self: *Notifications, window: *z.Window) void {
        self.window = window;
    }

    pub fn view(self: *const Notifications, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().p(6).gap(3).items(.start), .children = &.{
            ui.button(.{ .label = "Notify", .onClick = post }),
            ui.button(.{
                .label = "Replace the last one",
                .variant = .secondary,
                .enabled = self.shown != .none,
                .onClick = replace,
            }),
            ui.button(.{
                .label = "Take it back",
                .variant = .ghost,
                .enabled = self.shown != .none,
                .onClick = takeBack,
            }),
            ui.text(.{ .value = self.answer.text(), .style = s.fg(.muted) }),
        } });
    }

    fn post(self: *Notifications) void {
        self.posted += 1;
        var buffer: [40]u8 = undefined;
        const title = std.fmt.bufPrint(&buffer, "Build {d} finished", .{self.posted});
        self.shown = self.window.?.notifyWith(self, .{
            .title = title catch "Build finished",
            .body = "All tests passed.",
            .buttons = &.{
                .{ .id = "open", .label = "Open" },
                .{ .id = "later", .label = "Later" },
            },
        }, answered);
    }

    fn replace(self: *Notifications) void {
        self.takeBack();
        self.post();
    }

    fn takeBack(self: *Notifications) void {
        self.window.?.closeNotification(self.shown);
    }

    fn answered(self: *Notifications, result: z.NotificationResult) void {
        var buffer: [64]u8 = undefined;
        self.answer.set(switch (result.kind) {
            .activated => std.fmt.bufPrint(&buffer, "You pressed \"{s}\"", .{
                result.action[0..@min(result.action.len, 32)],
            }) catch "",
            .closed => std.fmt.bufPrint(&buffer, "It was closed ({t})", .{
                result.reason,
            }) catch "",
            .failed => "This desktop shows no notifications",
        });
        // An older one closing says nothing about the one shown now.
        if (result.id == self.shown) self.shown = .none;
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-notifications" });
    defer app.deinit();

    var notifications: Notifications = .{};
    _ = try app.open(&notifications, .{ .title = "Notifications", .width = 420, .height = 240 });
    try app.run();
}
