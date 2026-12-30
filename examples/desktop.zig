//! Desktop services from an app (`zig build run-desktop`): the desktop's own
//! file dialogs, opening links and files, notifications and keeping the
//! session awake, all through `zer0.Ui`, with answers as actions.
const std = @import("std");
const zer0 = @import("zer0");
const os = zer0.os;

const DesktopApp = struct {
    pub const Action = union(enum) {
        open_files,
        save_as,
        pick_folder,
        picked: zer0.FileDialogResult,
        show_last,
        opened: zer0.OpenResult,
        notify,
        noted: zer0.NotificationResult,
        keep_awake,
    };

    graph: *zer0.Graph,
    ui: ?zer0.Ui(Action) = null,
    /// Bumped whenever `status` changes, so the view reads something new.
    revision: zer0.Cell(u64),
    awake: zer0.Cell(bool),
    status_buf: [512]u8 = undefined,
    status_len: usize = 0,
    last_buf: [std.Io.Dir.max_path_bytes]u8 = undefined,
    last_len: usize = 0,

    pub fn init(graph: *zer0.Graph) !DesktopApp {
        return .{
            .graph = graph,
            .revision = try zer0.Cell(u64).create(graph, 0),
            .awake = try zer0.Cell(bool).create(graph, false),
        };
    }

    pub fn onStart(self: *DesktopApp, handle: zer0.Ui(Action)) !void {
        self.ui = handle;
        try self.say("Ready.", .{});
    }

    fn say(self: *DesktopApp, comptime fmt: []const u8, args: anytype) !void {
        // A message too long for the buffer is dropped rather than cut inside a character.
        self.status_len = if (std.fmt.bufPrint(&self.status_buf, fmt, args)) |s| s.len else |_| 0;
        try self.revision.set(try self.revision.get() + 1);
    }

    pub fn view(self: *DesktopApp, v: *zer0.View(Action)) !void {
        _ = try v.read(self.revision);
        var root = try v.column(.app, .{ .width = .fill, .height = .fill, .padding = zer0.Insets.all(28), .gap = 14 });
        try root.label(.title, "Desktop services", .{ .role = .heading1, .heading_level = 1, .font_size = 22 });
        var files = try root.row(.files, .{ .gap = 10 });
        try files.button(.open, .{ .label = "Open files…", .activate = .open_files });
        try files.button(.save, .{ .label = "Save as…", .variant = .secondary, .activate = .save_as });
        try files.button(.folder, .{ .label = "Pick a folder…", .variant = .secondary, .activate = .pick_folder });
        try files.button(.show, .{ .label = "Show in folder", .variant = .quiet, .enabled = .val(self.last_len > 0), .activate = .show_last });
        var rest = try root.row(.rest, .{ .gap = 10, .align_items = .center });
        try rest.button(.notify, .{ .label = "Notify me", .activate = .notify });
        try rest.checkbox(.awake, .{ .label = "Keep the screen awake", .checked = .bind(self.awake), .activate = .keep_awake });
        try root.link(.zig, "ziglang.org", .{ .url = "https://ziglang.org/" });
        try root.label(.status, self.status_buf[0..self.status_len], .{ .wrap = .word, .color = .theme(.muted) });
    }

    pub fn onAction(self: *DesktopApp, action: Action) !void {
        const ui = self.ui orelse return;
        switch (action) {
            .open_files => ui.showFileDialog(.{
                .title = "Open files",
                .multiple = true,
                .filters = &.{
                    .{ .name = "Text", .globs = &.{ "*.txt", "*.md" }, .mimes = &.{"text/plain"} },
                    .{ .name = "Images", .mimes = &.{"image/*"} },
                    .{ .name = "Everything", .globs = &.{"*"} },
                },
                .choices = &.{.{ .id = "readonly", .label = "Open read-only", .initial = "false" }},
            }, .to(.picked)),
            .save_as => ui.showFileDialog(.{ .kind = .save, .title = "Save note", .file_name = "note.txt", .accept_label = "_Save" }, .to(.picked)),
            .pick_folder => ui.showFileDialog(.{ .kind = .folder, .title = "Pick a folder" }, .to(.picked)),
            .picked => |r| switch (r.status) {
                .accepted => {
                    if (r.paths.len > 0) {
                        const first = r.paths[0];
                        self.last_len = @min(first.len, self.last_buf.len);
                        @memcpy(self.last_buf[0..self.last_len], first[0..self.last_len]);
                    }
                    try self.say("Picked {d} item(s){s}{s}.", .{ r.paths.len, if (r.paths.len > 0) ": " else "", self.last_buf[0..self.last_len] });
                },
                .cancelled => try self.say("Dialog cancelled.", .{}),
                .failed => try self.say("No file dialog on this desktop (is xdg-desktop-portal running?).", .{}),
            },
            .show_last => ui.openPath(self.last_buf[0..self.last_len], .show_in_folder, .to(.opened)),
            .opened => |r| try self.say("Opening: {s}.", .{@tagName(r.status)}),
            .notify => _ = ui.notify(.{
                .title = "zer0 says hello",
                .body = "Click a button, or the notification to bring the window back.",
                .buttons = &.{.{ .id = "again", .label = "Again" }},
                .category = "im.received",
            }, .{ .done = .to(.noted) }),
            .noted => |n| switch (n.kind) {
                .activated => try self.say("Notification clicked: {s}.", .{n.action}),
                .closed => try self.say("Notification closed ({s}).", .{@tagName(n.reason)}),
                .failed => try self.say("No notification service on this desktop.", .{}),
            },
            .keep_awake => {
                const on = !try self.awake.get();
                try self.awake.set(on);
                ui.setInhibit(.{ .idle = on }, "The zer0 desktop example was asked to");
                try self.say("{s}", .{if (on) "Keeping the screen awake." else "The screen may sleep again."});
            },
        }
    }

    /// Answers nobody waits for, such as the link's, land here.
    pub fn onOsEvent(self: *DesktopApp, event: os.Event) !void {
        switch (event.data) {
            .open_result => |r| try self.say("Link opened: {s}.", .{@tagName(r.status)}),
            else => {},
        }
    }
};

pub fn main(init: std.process.Init) !void {
    try zer0.run(DesktopApp, init.gpa, init.io, .{
        .title = "zer0  /  Desktop services",
        .app_id = "zer0-desktop",
        .width = 640,
        .height = 300,
    });
}
