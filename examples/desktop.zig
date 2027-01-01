//! What the desktop does for an app (`zig build run-desktop`): its dialogs for
//! files, opening a link or a folder, notifications and keeping the screen
//! awake.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-desktop" });
    defer app.deinit();

    var desktop: Desktop = .{};
    _ = try app.open(&desktop, .{
        .title = "Desktop services",
        .width = 640,
        .height = 300,
    });
    try app.run();
}

const text_files: z.FileDialog = .{
    .title = "Open files",
    .multiple = true,
    .filters = &.{
        .{
            .name = "Text",
            .globs = &.{ "*.txt", "*.md" },
            .mimes = &.{"text/plain"},
        },
        .{ .name = "Images", .mimes = &.{"image/*"} },
        .{ .name = "Everything", .globs = &.{"*"} },
    },
};

const Desktop = struct {
    const UI = z.UI(Desktop);

    window: ?*z.Window = null,
    awake: bool = false,
    status: z.TextBuffer(512) = .init("Ready."),
    /// The file picked last.
    last: z.TextBuffer(std.Io.Dir.max_path_bytes) = .init(""),

    pub fn onOpen(self: *Desktop, window: *z.Window) void {
        self.window = window;
    }

    pub fn view(self: *const Desktop, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().p(7).gap(3.5).items(.start),
            .children = &.{
                ui.text(.{
                    .value = "Desktop services",
                    .heading = 1,
                    .style = s.text(.xl2).font(.semibold),
                }),
                self.files(ui),
                ui.row(.{ .style = s.gap(4).items(.center), .children = &.{
                    ui.button(.{ .label = "Notify me", .onClick = notify }),
                    ui.checkbox(.{
                        .label = "Keep the screen awake",
                        .on = self.awake,
                        .onClick = keepAwake,
                    }),
                } }),
                ui.link(.{ .label = "ziglang.org", .url = "https://ziglang.org/" }),
                ui.text(.{ .value = self.status.text(), .style = s.fg(.muted) }),
            },
        });
    }

    fn files(self: *const Desktop, ui: *UI) UI.Node {
        return ui.row(.{ .style = s.gap(2.5), .children = &.{
            ui.button(.{ .label = "Open files…", .onClick = openFiles }),
            ui.button(.{
                .label = "Save as…",
                .variant = .secondary,
                .onClick = saveAs,
            }),
            ui.button(.{
                .label = "Pick a folder…",
                .variant = .secondary,
                .onClick = pickFolder,
            }),
            ui.button(.{
                .label = "Show in folder",
                .variant = .ghost,
                .enabled = self.last.text().len > 0,
                .onClick = showLast,
            }),
        } });
    }

    // ---- files ----

    fn openFiles(self: *Desktop) void {
        self.window.?.askForFile(self, text_files, picked);
    }

    fn saveAs(self: *Desktop) void {
        self.window.?.askForFile(self, .{
            .kind = .save,
            .title = "Save note",
            .file_name = "note.txt",
        }, picked);
    }

    fn pickFolder(self: *Desktop) void {
        self.window.?.askForFile(self, .{
            .kind = .folder,
            .title = "Pick a folder",
        }, picked);
    }

    fn picked(self: *Desktop, result: z.FileResult) void {
        switch (result.status) {
            .accepted => {
                if (result.paths.len == 0) return;
                self.last.set(result.paths[0]);
                self.say("Picked {d}: {s}", .{ result.paths.len, result.paths[0] });
            },
            .cancelled => self.say("Nothing was picked.", .{}),
            .failed => self.say("This desktop has no dialog for files.", .{}),
        }
    }

    fn showLast(self: *Desktop) void {
        self.window.?.showInFolder(self.last.text());
    }

    // ---- everything else ----

    fn notify(self: *Desktop) void {
        _ = self.window.?.notifyWith(self, .{
            .title = "zer0 says hello",
            .body = "Click here to bring the window back.",
            .buttons = &.{.{ .id = "again", .label = "Again" }},
        }, noticed);
    }

    fn noticed(self: *Desktop, result: z.NotificationResult) void {
        switch (result.kind) {
            .activated => self.say("Clicked: {s}", .{result.action}),
            .closed => self.say("Notification closed: {t}", .{result.reason}),
            .failed => self.say("This desktop shows no notifications.", .{}),
        }
    }

    fn keepAwake(self: *Desktop) void {
        self.awake = !self.awake;
        self.window.?.inhibit(.{ .idle = self.awake }, "You asked the example to");
        self.say("The screen {s}.", .{
            if (self.awake) "stays awake" else "may sleep again",
        });
    }

    /// Words too long for the line are left out.
    fn say(self: *Desktop, comptime format: []const u8, args: anytype) void {
        var buffer: [512]u8 = undefined;
        self.status.set(std.fmt.bufPrint(&buffer, format, args) catch return);
    }
};
