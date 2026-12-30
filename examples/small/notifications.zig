//! Desktop notifications (`zig build run-notifications`): one with buttons,
//! one that takes the place of the last, and taking one back. Clicks on them
//! come back as actions.
const std = @import("std");
const zer0 = @import("zer0");

const Notifications = struct {
    pub const Action = union(enum) { post, replace, dismiss, answered: zer0.NotificationResult };

    ui: ?zer0.Ui(Action) = null,
    /// The notification on screen, to replace or take back.
    shown: zer0.NotificationId = .none,
    posted: u32 = 0,
    answer: [64]u8 = undefined,
    answer_len: usize = 0,
    dirty: bool = false,

    pub fn init(_: *zer0.Graph) !Notifications {
        return .{};
    }

    pub fn onStart(self: *Notifications, ui: zer0.Ui(Action)) !void {
        self.ui = ui;
    }

    pub fn consumeNeedsRebuild(self: *Notifications) bool {
        defer self.dirty = false;
        return self.dirty;
    }

    pub fn view(self: *Notifications, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 12, .align_items = .start });
        try page.button(.post, .{ .label = "Notify", .activate = .post });
        try page.button(.replace, .{ .label = "Replace the last one", .variant = .secondary, .enabled = .val(self.shown != .none), .activate = .replace });
        try page.button(.dismiss, .{ .label = "Take it back", .variant = .quiet, .enabled = .val(self.shown != .none), .activate = .dismiss });
        const answer = self.answer[0..self.answer_len];
        try page.label(.answer, if (answer.len > 0) answer else "What you do with it shows up here.", .{ .color = .theme(.muted) });
    }

    fn post(self: *Notifications) void {
        self.posted += 1;
        var title: [40]u8 = undefined;
        self.shown = self.ui.?.notify(.{
            .title = std.fmt.bufPrint(&title, "Build {d} finished", .{self.posted}) catch "Build finished",
            .body = "All tests passed.",
            .buttons = &.{ .{ .id = "open", .label = "Open" }, .{ .id = "later", .label = "Later" } },
        }, .{ .done = .to(.answered) });
    }

    pub fn onAction(self: *Notifications, act: Action) !void {
        self.dirty = true;
        switch (act) {
            .post => self.post(),
            .replace => {
                self.ui.?.closeNotification(self.shown);
                self.post();
            },
            .dismiss => self.ui.?.closeNotification(self.shown),
            .answered => |r| {
                const text = switch (r.kind) {
                    .activated => try std.fmt.bufPrint(&self.answer, "You pressed \"{s}\"", .{r.action[0..@min(r.action.len, 32)]}),
                    .closed => try std.fmt.bufPrint(&self.answer, "It was closed ({t})", .{r.reason}),
                    .failed => try std.fmt.bufPrint(&self.answer, "This desktop shows no notifications", .{}),
                };
                self.answer_len = text.len;
                // An older one closing says nothing about the one shown now.
                if (r.id == self.shown) self.shown = .none;
            },
        }
    }
};

pub const main = zer0.entry(Notifications, .{ .title = "Notifications", .app_id = "zer0-notifications", .width = 420, .height = 240 });
