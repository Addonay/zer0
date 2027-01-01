//! A notebook of one file (`zig build run-editor`): line numbers, undo, and a
//! save with Ctrl+S that never leaves half a file behind. It writes
//! `zer0-note.txt` in the folder it is started from.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

const paper = z.light.with(.{
    .colors = .{
        .background = 0xf8f7f2,
        .surface = 0xedece5,
        .border = 0xdcdbd2,
        .primary = 0x266554,
        .text = 0x28332e,
        .muted = 0x989b94,
        .warning = 0xd69046,
    },
});

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{
        .app_id = "zer0-editor",
        .theme = &paper,
    });
    defer app.deinit();

    var editor: Editor = .{ .gpa = init.gpa, .io = init.io };
    defer editor.deinit();
    try editor.load();
    _ = try app.open(&editor, .{ .title = "Field notes", .width = 800, .height = 500 });
    try app.run();
}

const file_name = "zer0-note.txt";
const max_bytes = 64 * 1024;
const text_size = 15;
const leading = 1.6;

const sample =
    \\Field notes
    \\
    \\The light changed just after five.
    \\Across the water, the old ferry made a slow turn.
    \\
    \\Start typing here, or press Ctrl+A to replace this note.
;

const Editor = struct {
    pub const Key = union(enum) { note, line: usize };
    const UI = z.UI(Editor);

    gpa: std.mem.Allocator,
    io: std.Io,
    window: ?*z.Window = null,
    text: std.ArrayList(u8) = .empty,
    saved: bool = false,
    /// A file of that name was there, or is by now. One made by another
    /// program in the meantime is not written over.
    owns_file: bool = false,
    caret: z.Caret = .{},

    fn deinit(self: *Editor) void {
        self.text.deinit(self.gpa);
    }

    fn load(self: *Editor) !void {
        const folder = std.Io.Dir.cwd();
        const limit: std.Io.Limit = .limited(max_bytes);
        const found = folder.readFileAlloc(self.io, file_name, self.gpa, limit);
        const bytes = found catch |err| switch (err) {
            error.FileNotFound => return self.text.appendSlice(self.gpa, sample),
            else => return err,
        };
        self.text = .fromOwnedSlice(bytes);
        self.owns_file = true;
        self.saved = true;
    }

    pub fn onOpen(self: *Editor, window: *z.Window) void {
        self.window = window;
        window.focus(.note);
    }

    pub fn view(self: *const Editor, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().face(.mono),
            .shortcuts = &.{.{
                .key = .key_s,
                .ctrl = true,
                .onPress = UI.attempt(save),
            }},
            .children = &.{ self.head(ui), self.page(ui), self.foot(ui) },
        });
    }

    fn head(self: *const Editor, ui: *UI) UI.Node {
        return ui.row(.{
            .style = s.h(14).px(6).gap(3).items(.center).rigid().bg(.surface),
            .children = &.{
                ui.box(.{
                    .style = s.size(2.5).rounded(.full)
                        .bg(if (self.saved) .primary else .warning),
                }),
                ui.text(.{ .value = file_name, .style = s.grow() }),
                ui.button(.{
                    .label = "Save",
                    .tip = "Ctrl+S",
                    .onClick = UI.attempt(save),
                }),
            },
        });
    }

    /// The numbers and the note scroll as one.
    fn page(self: *const Editor, ui: *UI) UI.Node {
        const lines = std.mem.countScalar(u8, self.text.items, '\n') + 1;
        var numbers = ui.beginCol(.{ .style = s.w(12).py(2).rigid() });
        for (1..lines + 1) |line| numbers.append(ui.text(.{
            .key = .{ .line = line },
            .value = ui.fmt("{d}", .{line}),
            .style = s.pr(3).textRight().textPx(text_size).leading(leading)
                .fg(if (line == self.caret.line) .primary else .muted),
        }));
        return ui.scroll(.{
            .style = s.grow().p(2),
            .children = &.{ui.row(.{ .style = s.wFull(), .children = &.{
                numbers.end(),
                ui.textArea(.{
                    .key = .note,
                    .label = "Note",
                    .value = self.text.items,
                    .rows = @intCast(lines),
                    .wrap = false,
                    .tabs = true,
                    .max_bytes = max_bytes,
                    .onChange = UI.attempt(edit),
                    .onCaret = moved,
                    .style = s.grow().py(2).textPx(text_size).leading(leading)
                        .borderPx(0).bg(.transparent).focus(s.border(.transparent)),
                }),
            } })},
        });
    }

    fn foot(self: *const Editor, ui: *UI) UI.Node {
        const place = .{ self.caret.line, self.caret.column };
        return ui.row(.{
            .style = s.h(8).px(6).gap(6).items(.center).rigid().bg(.surface).text(.sm),
            .children = &.{
                ui.text(.{
                    .value = if (self.saved) "Saved" else "Unsaved edits",
                    .style = s.grow().fg(.primary),
                }),
                ui.text(.{ .value = ui.fmt("Ln {d}  Col {d}", place) }),
                ui.text(.{ .value = "UTF-8" }),
            },
        });
    }

    fn edit(self: *Editor, text: []const u8) !void {
        self.text.clearRetainingCapacity();
        try self.text.appendSlice(self.gpa, text);
        self.saved = false;
    }

    fn moved(self: *Editor, caret: z.Caret) void {
        self.caret = caret;
        self.window.?.reveal(Key{ .line = caret.line });
    }

    /// Written next to the file first, which then takes its place at once.
    fn save(self: *Editor) !void {
        var file = try std.Io.Dir.cwd().createFileAtomic(self.io, file_name, .{
            .replace = self.owns_file,
        });
        defer file.deinit(self.io);
        try file.file.writeStreamingAll(self.io, self.text.items);
        if (self.owns_file) try file.replace(self.io) else try file.link(self.io);
        self.owns_file = true;
        self.saved = true;
    }

    /// What a failed save ends up in.
    pub fn onError(self: *Editor, err: anyerror) void {
        self.window.?.toastWith(self, .{
            .title = "The note was not saved",
            .text = @errorName(err),
            .tone = .danger,
            .action = "Try again",
            .onAction = UI.attempt(save),
        });
    }
};
